//! Identify qualified callback scenes and decide which source staging instructions they omit.
const std = @import("std");
const region = @import("region.zig");
const script_match = @import("field_script_match.zig");

pub const Scene = enum {
    mina_departure,
    mina_dance,
    kimberly_letter,
    kouan_guard_scene,
    kouan_rescue,
    final_court_council,
    final_court_departure,
    warriors_house,
    village_departure,
    village_return,
    castle_staging,
    castle_battle,
    castle_aftermath,
    late_village_arrival,
    late_village_choice,
    late_village_reply,
    tigerwolf_terrace,
    tigerwolf_entry,
    tigerwolf_meeting,
    tigerwolf_flight,
    tigerwolf_door,
    tigerwolf_warning,
    seek_rescue,
    seek_farewell,
    seek_scenery,
    castle_rescue_battle,
    castle_rescue_reply,
    castle_rescue_recruit,
    castle_rescue_exit_warning,
    hermitage_abduction,
    hermitage_boat,
    moravia_kessler,
    moravia_ledon,
    moravia_gate,
    siege_arrival,
    siege_greeting,
    siege_actor_move,
    siege_choice,
    siege_briefing,
    siege_departure,
    siege_blocked_exit,
    soniere_escape,
    soniere_open,
    soniere_close,
    soniere_door,
    scouting_battle,
    scouting_party,
    scouting_order,
    scouting_reply,
    scouting_block,
    scouting_recruit,
    scouting_growth,
    dragon_grass,
    fortress_search,
    fortress_search_reply,
    fortress_flight,
    fortress_leave,
    fortress_recruit,
    qlon_release,
    qlon_orders,
    qlon_reply,
    qlon_exit,
    lorimar_gate,
    lorimar_reply,
    lorimar_recruit,
    lorimar_followup,
    warriors_hix,
    warriors_tengaar,
    warriors_reply,
    warriors_return,
    kirov_arrival,
    kirov_battle,
    kirov_departure,
    kirov_meeting,
    kirov_recruit,
    kirov_cups,
    kirov_exit,
    manor_rune,
    manor_intro,
    manor_ted_join,
    manor_party_join,
    manor_ted_choice,
    manor_leave,
    manor_reposition,
    manor_departure,
    manor_reply,
    gallery_rehearsal,
    entrance_party,
    entrance_warning,
    entrance_reply,
    castle_founding,
    dock_transfer,
    dock_transfer_mode,
    castle_council_transfer,
    late_toran_departure,
    inn_early_reply,
    inn_hall_reply,
    bandit_intro,
    bandit_door,
    forest_gate,
    astral_reward,
    manor_escort,
    krin_departure,
    pannu_search,
    pannu_greeting,
    pannu_departure,
    soniere_entrance,
    soniere_entrance_reply,
    kalekka_watch,
    shasarazade_entry,
    shasarazade_watch,
    seika_entrance,
    seika_reunion,
    kouan_exterior,
    palace_war,
    palace_war_prelude,
    palace_debrief,
    palace_recruit_debug,
    gregminster_muster,
    gregminster_muster_reply,
    fixed_box_reply,
    milich_town_choice,
    milich_town_reply,
    capital_patrol_warning,
};

const Reply = struct {
    scene: Scene,
    prefix: []const u8,
    speaker: u8,
    text: u8,
    story_edit: ?[2]u8 = null,

    fn matches(self: Reply, graph: region.FieldGraph) bool {
        // Replies are linear and contain only talk, waits, story edits and
        // actor staging. The opening cue selects the resident and variant.
        for (graph.instructions) |instruction| {
            if (instruction.successors.len > 1) return false;
            switch (instruction.row.op) {
                2,
                8,
                9,
                0x0A,
                0x0B,
                0x0C,
                0x11,
                0x12,
                0x17,
                0x18,
                0x1C,
                0x29,
                7,
                0x10,
                0x30...0x33,
                0x36...0x38,
                0x3A,
                0x3B,
                0x41,
                0x46,
                0xFD,
                => {},
                else => return false,
            }
        }
        if (graph.instructions[graph.instructions.len - 1].row.op != 0xFD or
            !graph.hasInstruction(0x12, &.{ 0, self.speaker }) or
            !graph.hasInstruction(0x1C, &.{ 0, 0, self.text })) return false;
        if (self.story_edit) |flag| return graph.hasInstruction(9, &flag) or graph.hasInstruction(0x29, &flag);
        return true;
    }
};

pub fn identify(allocator: std.mem.Allocator, data: []const u8, start: usize) !?Scene {
    const raw = data[start..];
    const replies = [_]Reply{
        .{ .scene = .milich_town_reply, .prefix = &.{ 9, 0xC3, 0x80, 0x11, 0x80, 3, 0x0B, 7 }, .speaker = 61, .text = 0x35, .story_edit = .{ 0xC3, 0x80 } },
        .{ .scene = .gregminster_muster_reply, .prefix = &.{ 0x11, 0x80, 2, 0x0B, 2 }, .speaker = 27, .text = 2, .story_edit = .{ 25, 2 } },
        .{ .scene = .scouting_reply, .prefix = &.{ 0x41, 0x19, 0x29, 0xC6, 0x10, 0x0B, 3 }, .speaker = 27, .text = 0x21, .story_edit = .{ 0xC6, 0x10 } },
        .{ .scene = .qlon_reply, .prefix = &.{ 0x41, 0x19, 9, 0xC5, 8, 0x0B, 11 }, .speaker = 35, .text = 0x2E, .story_edit = .{ 0xC5, 8 } },
        .{ .scene = .warriors_reply, .prefix = &.{ 9, 0xCE, 0x20, 0x0B, 11 }, .speaker = 140, .text = 0x54, .story_edit = .{ 0xCE, 0x20 } },
        .{ .scene = .final_court_council, .prefix = &.{ 0x0A, 40, 8, 2, 100, 0x0A, 20 }, .speaker = 32, .text = 0x46, .story_edit = .{ 44, 8 } },
        .{ .scene = .pannu_greeting, .prefix = &.{ 0x10, 23, 22, 0x3B, 3, 8, 2, 4, 0x36 }, .speaker = 9, .text = 4, .story_edit = .{ 17, 0x40 } },
    };
    for (replies) |reply| {
        if (!std.mem.startsWith(u8, raw, reply.prefix)) continue;
        const graph = region.fieldGraph(allocator, data, start, 64) catch |err| {
            if (err == error.OutOfMemory) return err;
            continue;
        };
        defer graph.deinit(allocator);
        if (reply.matches(graph)) return reply.scene;
    }
    if (std.mem.startsWith(u8, raw, &.{ 9, 0xC3, 0x40, 0x32 })) {
        if (region.fieldGraph(allocator, data, start, 64)) |graph| {
            defer graph.deinit(allocator);
            const last = graph.instructions[graph.instructions.len - 1];
            if (last.row.op == 3 and std.mem.eql(u8, last.row.operands, &.{ 0, 68, 61 }) and
                last.successors.len == 0 and graph.hasInstruction(0x12, &.{ 0, 17 }) and
                graph.hasInstruction(0x12, &.{ 0, 21 })) return .mina_departure;
        } else |err| {
            if (err == error.OutOfMemory) return err;
        }
    }
    return identifyLiteral(raw) orelse try identifyScript(allocator, data, start);
}

const ScriptRule = struct {
    scene: Scene,
    opening: []const u8,
    shape: script_match.Shape = .{},
    cues: []const script_match.Cue,
};

const scripts = [_]ScriptRule{
    // Choices.
    .{ .scene = .milich_town_choice, .opening = &.{ 11, 2, 18, 0, 98, 28, 0, 3, 6, 2, 12 }, .shape = .{ .choices = 1 }, .cues = &.{
        .{ .op = .recruit, .operands = &.{98} },
        .{ .op = .speaker, .operands = &.{ 0, 98 } },
        .{ .op = .dialogue_page, .operands = &.{ 0, 3, 10 } },
    } },
    .{ .scene = .mina_dance, .opening = &.{ 11, 2, 18, 0, 61, 28, 0, 3, 19 }, .shape = .{ .choices = 1, .transfers = 1 }, .cues = &.{
        .{ .op = .recruit, .operands = &.{61} },
        .{ .op = .item_award, .operands = &.{ 0, 61, 13 } },
        .{ .op = .transfer, .operands = &.{ 0, 71, 61 } },
    } },
    .{ .scene = .mina_dance, .opening = &.{ 11, 2, 18, 0, 61, 28, 0, 3, 19 }, .shape = .{ .choices = 1 }, .cues = &.{
        .{ .op = .speaker, .operands = &.{ 0, 61 } },
        .{ .op = .dialogue_page, .operands = &.{ 0, 3, 27 } },
        .{ .op = .main_request, .operands = &.{57} },
    } },
    .{ .scene = .palace_debrief, .opening = &.{ 11, 4, 18, 0, 118, 28, 0, 0, 8 }, .shape = .{ .choices = 1, .transfers = 1, .ends = 0 }, .cues = &.{
        .{ .op = .speaker, .operands = &.{ 0, 77 } },
        .{ .op = .set_story, .operands = &.{ 33, 8 } },
        .{ .op = .transfer, .operands = &.{ 0, 255, 255 } },
    } },
    .{ .scene = .late_village_choice, .opening = &.{ 9, 213, 2, 16, 23, 45 }, .shape = .{ .choices = 1, .transfers = 2, .ends = 0 }, .cues = &.{
        .{ .op = .set_story, .operands = &.{ 213, 8 } },
        .{ .op = .speaker, .operands = &.{ 0, 1 } },
        .{ .op = .transfer, .operands = &.{ 250, 4, 1, 23, 24, 19 } },
    } },
    .{ .scene = .castle_rescue_recruit, .opening = &.{ 11, 9, 18, 0, 107, 28, 0, 2 }, .shape = .{ .choices = 1 }, .cues = &.{
        .{ .op = .recruit, .operands = &.{107} },
        .{ .op = .item_award, .operands = &.{ 0, 107, 47 } },
        .{ .op = .speaker, .operands = &.{ 0, 107 } },
    } },
    .{ .scene = .hermitage_abduction, .opening = &.{ 9, 194, 1, 16, 27, 18 }, .shape = .{ .choices = 1 }, .cues = &.{
        .{ .op = .overlay_callback, .operands = &.{ 11, 0, 128, 1 } },
        .{ .op = .speaker, .operands = &.{ 0, 2 } },
        .{ .op = .dialogue_page, .operands = &.{ 0, 0, 17 } },
    } },
    .{ .scene = .hermitage_boat, .opening = &.{ 23, 128, 18, 1, 8, 28, 1, 1, 3 }, .shape = .{ .choices = 1, .transfers = 1 }, .cues = &.{
        .{ .op = .dialogue_page, .operands = &.{ 1, 1, 4 } },
        .{ .op = .scene_mode, .operands = &.{12} },
        .{ .op = .transfer, .operands = &.{ 251, 10, 52, 85 } },
    } },
    .{ .scene = .moravia_kessler, .opening = &.{ 9, 199, 4, 11, 0, 18, 0, 40 }, .shape = .{ .choices = 1 }, .cues = &.{
        .{ .op = .recruit, .operands = &.{40} },
        .{ .op = .item_award, .operands = &.{ 0, 40, 15 } },
        .{ .op = .speaker, .operands = &.{ 0, 40 } },
    } },
    .{ .scene = .moravia_ledon, .opening = &.{ 9, 199, 8, 11, 1, 18, 0, 78 }, .shape = .{ .choices = 1 }, .cues = &.{
        .{ .op = .recruit, .operands = &.{78} },
        .{ .op = .speaker, .operands = &.{ 0, 78 } },
        .{ .op = .dialogue_page, .operands = &.{ 0, 0, 25 } },
    } },
    .{ .scene = .moravia_gate, .opening = &.{ 9, 199, 2, 16, 32, 36 }, .shape = .{ .choices = 2 }, .cues = &.{
        .{ .op = .speaker, .operands = &.{ 0, 13 } },
        .{ .op = .dialogue_page, .operands = &.{ 0, 0, 21 } },
        .{ .op = .main_request, .operands = &.{48} },
    } },
    .{ .scene = .siege_choice, .opening = &.{ 9, 211, 8, 16, 22, 55 }, .shape = .{ .choices = 2, .transfers = 1, .ends = 0 }, .cues = &.{
        .{ .op = .speaker, .operands = &.{ 0, 1 } },
        .{ .op = .dialogue_page, .operands = &.{ 0, 0, 14 } },
        .{ .op = .transfer, .operands = &.{ 0, 22, 55 } },
    } },
    .{ .scene = .soniere_escape, .opening = &.{ 9, 196, 4, 16, 9, 61 }, .shape = .{ .choices = 4, .transfers = 3, .ends = 0 }, .cues = &.{
        .{ .op = .party_leave, .operands = &.{255} },
        .{ .op = .recruit, .operands = &.{ 255, 17 } },
        .{ .op = .transfer, .operands = &.{ 250, 1, 20, 7, 24, 11 } },
    } },
    .{ .scene = .scouting_party, .opening = &.{ 9, 198, 8, 11, 0, 18, 0, 35 }, .shape = .{ .choices = 10 }, .cues = &.{
        .{ .op = .party_join, .operands = &.{2} },
        .{ .op = .inventory_edit, .operands = &.{ 0, 2 } },
        .{ .op = .set_story, .operands = &.{ 198, 2 } },
    } },
    .{ .scene = .scouting_order, .opening = &.{ 9, 198, 16, 11, 3 }, .shape = .{ .choices = 1, .ends = 2 }, .cues = &.{
        .{ .op = .speaker, .operands = &.{ 1, 8 } },
        .{ .op = .dialogue_page, .operands = &.{ 1, 0, 32 } },
        .{ .op = .main_request, .operands = &.{7} },
    } },
    .{ .scene = .scouting_growth, .opening = &.{ 11, 9, 18, 0, 68 }, .shape = .{ .choices = 1 }, .cues = &.{
        .{ .op = .recruit, .operands = &.{68} },
        .{ .op = .item_award, .operands = &.{ 0, 68, 21 } },
        .{ .op = .speaker, .operands = &.{ 0, 68 } },
    } },
    .{ .scene = .dragon_grass, .opening = &.{ 9, 209, 2, 16, 30, 43, 16, 26, 43 }, .shape = .{ .choices = 2, .transfers = 1, .ends = 0 }, .cues = &.{
        .{ .op = .speaker, .operands = &.{ 0, 29 } },
        .{ .op = .dialogue_page, .operands = &.{ 0, 0, 28 } },
        .{ .op = .transfer, .operands = &.{ 250, 5, 1, 10, 28, 6 } },
    } },
    .{ .scene = .fortress_search, .opening = &.{ 9, 208, 2, 16, 18, 22, 16, 23, 22 }, .shape = .{ .choices = 3, .transfers = 1 }, .cues = &.{
        .{ .op = .set_story, .operands = &.{ 208, 8 } },
        .{ .op = .transfer, .operands = &.{ 252, 0, 8, 2, 46 } },
        .{ .op = .speaker, .operands = &.{ 1, 17 } },
    } },
    .{ .scene = .fortress_search, .opening = &.{ 9, 208, 2, 16, 28, 22, 16, 23, 22 }, .shape = .{ .choices = 3, .transfers = 1 }, .cues = &.{
        .{ .op = .set_story, .operands = &.{ 208, 8 } },
        .{ .op = .transfer, .operands = &.{ 252, 0, 8, 2, 46 } },
        .{ .op = .speaker, .operands = &.{ 1, 17 } },
    } },
    .{ .scene = .fortress_search_reply, .opening = &.{ 17, 1, 1, 16, 21, 22, 17, 128, 3 }, .shape = .{ .choices = 1, .transfers = 1 }, .cues = &.{
        .{ .op = .set_story, .operands = &.{ 208, 8 } },
        .{ .op = .transfer, .operands = &.{ 252, 0, 8, 2, 46 } },
        .{ .op = .speaker, .operands = &.{ 0, 77 } },
    } },
    .{ .scene = .fortress_search_reply, .opening = &.{ 17, 2, 2, 16, 23, 24, 17, 128, 0 }, .shape = .{ .choices = 1, .transfers = 1 }, .cues = &.{
        .{ .op = .set_story, .operands = &.{ 208, 8 } },
        .{ .op = .transfer, .operands = &.{ 252, 0, 8, 2, 46 } },
        .{ .op = .speaker, .operands = &.{ 0, 77 } },
    } },
    .{ .scene = .fortress_recruit, .opening = &.{ 65, 74, 9, 208, 128, 9, 22, 8 }, .shape = .{ .choices = 1, .transfers = 1, .ends = 0 }, .cues = &.{
        .{ .op = .set_story, .operands = &.{ 220, 32 } },
        .{ .op = .recruit, .operands = &.{19} },
        .{ .op = .transfer, .operands = &.{ 2, 23, 23 } },
    } },
    .{ .scene = .qlon_release, .opening = &.{ 9, 197, 1, 16, 24, 52, 16, 39, 52 }, .shape = .{ .choices = 3, .transfers = 3, .ends = 0 }, .cues = &.{
        .{ .op = .inventory_edit, .operands = &.{ 1, 17 } },
        .{ .op = .recruit, .operands = &.{75} },
        .{ .op = .transfer, .operands = &.{ 250, 1, 16, 0, 16, 43 } },
    } },
    .{ .scene = .qlon_release, .opening = &.{ 9, 197, 1, 16, 54, 52, 16, 39, 52 }, .shape = .{ .choices = 3, .transfers = 3, .ends = 0 }, .cues = &.{
        .{ .op = .inventory_edit, .operands = &.{ 1, 17 } },
        .{ .op = .recruit, .operands = &.{75} },
        .{ .op = .transfer, .operands = &.{ 250, 1, 16, 0, 16, 43 } },
    } },
    .{ .scene = .lorimar_gate, .opening = &.{ 9, 202, 1, 16 }, .shape = .{ .choices = 2 }, .cues = &.{
        .{ .op = .party_join, .operands = &.{0} },
        .{ .op = .inventory_edit, .operands = &.{ 0, 35 } },
        .{ .op = .speaker, .operands = &.{ 0, 35 } },
    } },
    .{ .scene = .lorimar_reply, .opening = &.{ 9, 202, 2, 16 }, .shape = .{ .choices = 3 }, .cues = &.{
        .{ .op = .party_join, .operands = &.{1} },
        .{ .op = .inventory_edit, .operands = &.{ 0, 1 } },
        .{ .op = .speaker, .operands = &.{ 0, 27 } },
    } },
    .{ .scene = .lorimar_recruit, .opening = &.{ 16, 35, 55, 17, 128, 3 }, .shape = .{ .choices = 2, .transfers = 1 }, .cues = &.{
        .{ .op = .recruit, .operands = &.{81} },
        .{ .op = .item_award, .operands = &.{ 2, 81, 3 } },
        .{ .op = .transfer, .operands = &.{ 0, 35, 55 } },
    } },
    .{ .scene = .lorimar_followup, .opening = &.{ 9, 202, 8 }, .shape = .{ .choices = 1, .ends = 2 }, .cues = &.{
        .{ .op = .speaker, .operands = &.{ 1, 8 } },
        .{ .op = .dialogue_page, .operands = &.{ 1, 0, 20 } },
        .{ .op = .main_request, .operands = &.{7} },
    } },
    .{ .scene = .lorimar_followup, .opening = &.{ 65, 25, 9, 202, 16 }, .shape = .{ .choices = 1 }, .cues = &.{
        .{ .op = .speaker, .operands = &.{ 1, 8 } },
        .{ .op = .dialogue_page, .operands = &.{ 1, 0, 22 } },
        .{ .op = .clear_story, .operands = &.{ 202, 16 } },
    } },
    .{ .scene = .warriors_hix, .opening = &.{ 9, 206, 1, 66, 22 }, .shape = .{ .choices = 9, .transfers = 1 }, .cues = &.{
        .{ .op = .item_award, .operands = &.{ 0, 63, 37 } },
        .{ .op = .set_story, .operands = &.{ 221, 128 } },
        .{ .op = .transfer, .operands = &.{ 252, 2, 1, 31, 58 } },
    } },
    .{ .scene = .warriors_tengaar, .opening = &.{ 65, 83, 9, 206, 4 }, .shape = .{ .choices = 4 }, .cues = &.{
        .{ .op = .recruit, .operands = &.{ 255, 35 } },
        .{ .op = .party_join, .operands = &.{1} },
        .{ .op = .item_award, .operands = &.{ 0, 33, 41 } },
    } },
    .{ .scene = .manor_rune, .opening = &.{ 50, 1, 2, 2, 0, 0, 5, 51 }, .shape = .{ .choices = 6 }, .cues = &.{
        .{ .op = .set_story, .operands = &.{ 5, 8 } },
        .{ .op = .party_leave, .operands = &.{6} },
        .{ .op = .speaker, .operands = &.{ 0, 2 } },
    } },
    .{ .scene = .manor_ted_choice, .opening = &.{ 65, 80, 16, 23, 36, 17, 128, 2 }, .shape = .{ .choices = 1, .transfers = 1, .ends = 0 }, .cues = &.{
        .{ .op = .speaker, .operands = &.{ 0, 108 } },
        .{ .op = .set_story, .operands = &.{ 5, 1 } },
        .{ .op = .transfer, .operands = &.{ 16, 50, 16 } },
    } },
    .{ .scene = .manor_departure, .opening = &.{ 16, 23, 36, 10, 10, 23, 5 }, .shape = .{ .choices = 3, .transfers = 1, .ends = 0 }, .cues = &.{
        .{ .op = .speaker, .operands = &.{ 1, 108 } },
        .{ .op = .set_story, .operands = &.{ 5, 32 } },
        .{ .op = .transfer, .operands = &.{ 0, 143, 33 } },
    } },
    .{ .scene = .manor_reply, .opening = &.{ 23, 0, 18, 1, 2, 4, 1, 0 }, .shape = .{ .choices = 1 }, .cues = &.{
        .{ .op = .dialogue_page, .operands = &.{ 1, 0, 44 } },
        .{ .op = .speaker, .operands = &.{ 1, 2 } },
        .{ .op = .dialogue_box, .operands = &.{ 1, 3 } },
    } },
    .{ .scene = .manor_reply, .opening = &.{ 11, 1, 18, 0, 6, 28, 0, 0, 11 }, .shape = .{ .choices = 1 }, .cues = &.{
        .{ .op = .set_story, .operands = &.{ 1, 1 } },
        .{ .op = .speaker, .operands = &.{ 0, 6 } },
        .{ .op = .dialogue_page, .operands = &.{ 0, 0, 13 } },
    } },
    // Transfers.
    .{ .scene = .palace_war_prelude, .opening = &.{ 10, 10, 72, 64, 65, 242, 42, 43 }, .shape = .{ .transfers = 1, .ends = 0 }, .cues = &.{
        .{ .op = .speaker, .operands = &.{ 1, 122 } },
        .{ .op = .set_story, .operands = &.{ 33, 4 } },
        .{ .op = .transfer, .operands = &.{ 1, 255, 255 } },
    } },
    .{ .scene = .palace_debrief, .opening = &.{ 50, 3, 2, 14, 5, 51, 11, 3 }, .shape = .{ .transfers = 1, .ends = 0 }, .cues = &.{
        .{ .op = .speaker, .operands = &.{ 0, 118 } },
        .{ .op = .set_story, .operands = &.{ 33, 2 } },
        .{ .op = .transfer, .operands = &.{ 0, 255, 255 } },
    } },
    .{ .scene = .palace_debrief, .opening = &.{ 10, 10, 11, 2, 18, 0, 23 }, .shape = .{ .transfers = 1, .ends = 0 }, .cues = &.{
        .{ .op = .speaker, .operands = &.{ 0, 35 } },
        .{ .op = .set_story, .operands = &.{ 33, 64 } },
        .{ .op = .transfer, .operands = &.{ 250, 11, 0, 0, 101, 130 } },
    } },
    .{ .scene = .palace_debrief, .opening = &.{ 10, 10, 23, 9, 18, 1, 157 }, .shape = .{ .transfers = 1, .ends = 0 }, .cues = &.{
        .{ .op = .speaker, .operands = &.{ 0, 35 } },
        .{ .op = .set_story, .operands = &.{ 33, 64 } },
        .{ .op = .transfer, .operands = &.{ 250, 11, 0, 0, 101, 130 } },
    } },
    .{ .scene = .kouan_exterior, .opening = &.{ 16, 31, 45, 17, 128, 0, 17, 3, 2, 11, 3, 18, 0, 15 }, .shape = .{ .transfers = 1, .ends = 0 }, .cues = &.{
        .{ .op = .speaker, .operands = &.{ 0, 15 } },
        .{ .op = .set_story, .operands = &.{ 47, 64 } },
        .{ .op = .transfer, .operands = &.{ 11, 35, 16 } },
    } },
    .{ .scene = .kouan_exterior, .opening = &.{ 17, 3, 3, 11, 3, 18, 0, 15, 28, 0, 0, 40, 2, 12 }, .shape = .{ .transfers = 1, .ends = 0 }, .cues = &.{
        .{ .op = .set_story, .operands = &.{ 13, 32 } },
        .{ .op = .clear_story, .operands = &.{ 47, 64 } },
        .{ .op = .transfer, .operands = &.{ 2, 12, 15 } },
    } },
    .{ .scene = .kouan_exterior, .opening = &.{ 17, 128, 1, 17, 3, 3, 11, 3, 18, 0, 15, 28, 0, 0 }, .shape = .{ .transfers = 1, .ends = 0 }, .cues = &.{
        .{ .op = .dialogue_page, .operands = &.{ 0, 0, 139 } },
        .{ .op = .set_story, .operands = &.{ 47, 128 } },
        .{ .op = .transfer, .operands = &.{ 2, 29, 19 } },
    } },
    .{ .scene = .final_court_departure, .opening = &.{ 77, 3, 6, 1, 77, 2, 6 }, .shape = .{ .transfers = 1, .ends = 0 }, .cues = &.{
        .{ .op = .speaker, .operands = &.{ 0, 67 } },
        .{ .op = .dialogue_page, .operands = &.{ 0, 0, 82 } },
        .{ .op = .transfer, .operands = &.{ 15, 0, 255 } },
    } },
    .{ .scene = .late_toran_departure, .opening = &.{ 65, 25, 10, 25, 10, 15, 77, 0, 5 }, .shape = .{ .transfers = 1 }, .cues = &.{
        .{ .op = .speaker, .operands = &.{ 0, 38 } },
        .{ .op = .set_story, .operands = &.{ 31, 1 } },
        .{ .op = .transfer, .operands = &.{ 252, 43, 0, 20, 20 } },
    } },
    .{ .scene = .late_toran_departure, .opening = &.{ 65, 25, 10, 25, 10, 15, 77, 0, 5 }, .shape = .{ .transfers = 1 }, .cues = &.{
        .{ .op = .speaker, .operands = &.{ 0, 38 } },
        .{ .op = .set_story, .operands = &.{ 31, 1 } },
        .{ .op = .transfer, .operands = &.{ 252, 43, 1, 20, 20 } },
    } },
    .{ .scene = .village_departure, .opening = &.{ 65, 105, 9, 205, 4 }, .shape = .{ .transfers = 1, .ends = 0 }, .cues = &.{
        .{ .op = .speaker, .operands = &.{ 1, 35 } },
        .{ .op = .dialogue_page, .operands = &.{ 1, 1, 4 } },
        .{ .op = .transfer, .operands = &.{ 250, 8, 0, 0, 23, 23 } },
    } },
    .{ .scene = .tigerwolf_flight, .opening = &.{ 9, 210, 8, 66, 19 }, .shape = .{ .transfers = 1 }, .cues = &.{
        .{ .op = .speaker, .operands = &.{ 0, 19 } },
        .{ .op = .dialogue_page, .operands = &.{ 0, 0, 25 } },
        .{ .op = .transfer, .operands = &.{ 252, 2, 2, 29, 18 } },
    } },
    .{ .scene = .siege_departure, .opening = &.{ 9, 211, 64, 50, 5, 3 }, .shape = .{ .transfers = 1, .ends = 0 }, .cues = &.{
        .{ .op = .speaker, .operands = &.{ 1, 112 } },
        .{ .op = .dialogue_page, .operands = &.{ 0, 0, 35 } },
        .{ .op = .transfer, .operands = &.{ 3, 26, 11 } },
    } },
    .{ .scene = .fortress_flight, .opening = &.{ 9, 208, 16, 80, 1, 89 }, .shape = .{ .transfers = 1 }, .cues = &.{
        .{ .op = .set_story, .operands = &.{ 37, 1 } },
        .{ .op = .battle, .operands = &.{ 255, 9 } },
        .{ .op = .transfer, .operands = &.{ 252, 3, 0, 23, 0 } },
    } },
    .{ .scene = .fortress_leave, .opening = &.{ 65, 83, 9, 208, 32, 32, 29 }, .shape = .{ .transfers = 1, .ends = 0 }, .cues = &.{
        .{ .op = .recruit, .operands = &.{ 255, 29 } },
        .{ .op = .speaker, .operands = &.{ 1, 19 } },
        .{ .op = .transfer, .operands = &.{ 1, 23, 15 } },
    } },
    .{ .scene = .qlon_exit, .opening = &.{ 16, 39, 75, 59, 2, 8, 17 }, .shape = .{ .transfers = 1, .ends = 0 }, .cues = &.{
        .{ .op = .speaker, .operands = &.{ 1, 35 } },
        .{ .op = .dialogue_page, .operands = &.{ 1, 0, 41 } },
        .{ .op = .transfer, .operands = &.{ 254, 40, 52 } },
    } },
    .{ .scene = .qlon_exit, .opening = &.{ 16, 39, 75, 8, 0, 30, 10, 10 }, .shape = .{ .transfers = 1, .ends = 0 }, .cues = &.{
        .{ .op = .actor_track, .operands = &.{ 2, 30 } },
        .{ .op = .actor_track_batch, .operands = &.{ 128, 6, 0, 2, 5, 5 } },
        .{ .op = .transfer, .operands = &.{ 254, 40, 52 } },
    } },
    .{ .scene = .kirov_arrival, .opening = &.{ 9, 203, 1, 16, 42, 64 }, .shape = .{ .transfers = 1, .ends = 0 }, .cues = &.{
        .{ .op = .speaker, .operands = &.{ 0, 140 } },
        .{ .op = .dialogue_page, .operands = &.{ 0, 0, 18 } },
        .{ .op = .transfer, .operands = &.{ 0, 42, 54 } },
    } },
    .{ .scene = .kirov_departure, .opening = &.{ 9, 204, 4, 8, 0, 10 }, .shape = .{ .transfers = 1, .ends = 0 }, .cues = &.{
        .{ .op = .speaker, .operands = &.{ 1, 121 } },
        .{ .op = .dialogue_page, .operands = &.{ 1, 1, 23 } },
        .{ .op = .transfer, .operands = &.{ 1, 39, 14 } },
    } },
    .{ .scene = .manor_leave, .opening = &.{ 16, 23, 40, 48, 7, 0, 1 }, .shape = .{ .transfers = 1, .ends = 0 }, .cues = &.{
        .{ .op = .speaker, .operands = &.{ 1, 2 } },
        .{ .op = .dialogue_page, .operands = &.{ 1, 2, 1 } },
        .{ .op = .transfer, .operands = &.{ 2, 23, 12 } },
    } },
    .{ .scene = .castle_founding, .opening = &.{ 10, 10, 50, 0, 4, 1, 0, 7, 1, 3, 5, 51 }, .shape = .{ .transfers = 1 }, .cues = &.{
        .{ .op = .recruit, .operands = &.{26} },
        .{ .op = .set_story, .operands = &.{ 12, 128 } },
        .{ .op = .transfer, .operands = &.{ 252, 34, 0, 10, 28 } },
    } },
    .{ .scene = .dock_transfer, .opening = &.{ 65, 25, 10, 25, 11, 0, 18, 0, 12 }, .shape = .{ .transfers = 1 }, .cues = &.{
        .{ .op = .speaker, .operands = &.{ 1, 31 } },
        .{ .op = .dialogue_page, .operands = &.{ 1, 0, 51 } },
        .{ .op = .transfer, .operands = &.{ 252, 24, 0, 255, 255 } },
    } },
    .{ .scene = .dock_transfer_mode, .opening = &.{ 65, 25, 10, 25, 11, 0, 18, 0, 12 }, .shape = .{ .transfers = 1 }, .cues = &.{
        .{ .op = .speaker, .operands = &.{ 1, 31 } },
        .{ .op = .dialogue_page, .operands = &.{ 1, 1, 51 } },
        .{ .op = .transfer, .operands = &.{ 252, 24, 0, 255, 255 } },
    } },
    .{ .scene = .castle_council_transfer, .opening = &.{ 65, 25, 10, 25, 50, 1, 0, 23, 3, 8, 0, 0 }, .shape = .{ .transfers = 1 }, .cues = &.{
        .{ .op = .speaker, .operands = &.{ 1, 17 } },
        .{ .op = .set_story, .operands = &.{ 31, 4 } },
        .{ .op = .transfer, .operands = &.{ 252, 24, 2, 255, 255 } },
    } },
    .{ .scene = .castle_council_transfer, .opening = &.{ 65, 25, 10, 25, 50, 1, 0, 23, 3, 8, 0, 0 }, .shape = .{ .transfers = 1 }, .cues = &.{
        .{ .op = .speaker, .operands = &.{ 1, 17 } },
        .{ .op = .set_story, .operands = &.{ 31, 4 } },
        .{ .op = .transfer, .operands = &.{ 252, 16, 2, 255, 255 } },
    } },
    .{ .scene = .manor_escort, .opening = &.{ 11, 2, 18, 0, 108, 28, 0, 2, 34, 2, 12, 23, 3 }, .shape = .{ .transfers = 1, .ends = 0 }, .cues = &.{
        .{ .op = .speaker, .operands = &.{ 1, 112 } },
        .{ .op = .dialogue_page, .operands = &.{ 1, 2, 44 } },
        .{ .op = .transfer, .operands = &.{ 1, 10, 11 } },
    } },
    .{ .scene = .pannu_departure, .opening = &.{ 16, 23, 14, 17, 128, 0, 17, 1, 2, 50, 0, 1, 3, 3 }, .shape = .{ .transfers = 1, .ends = 0 }, .cues = &.{
        .{ .op = .speaker, .operands = &.{ 1, 9 } },
        .{ .op = .set_story, .operands = &.{ 18, 1 } },
        .{ .op = .transfer, .operands = &.{ 11, 23, 9 } },
    } },
    .{ .scene = .shasarazade_entry, .opening = &.{ 16, 31, 20, 11, 0, 28, 0, 0, 1, 2, 12, 7, 13, 1 }, .shape = .{ .transfers = 1, .ends = 0 }, .cues = &.{
        .{ .op = .speaker, .operands = &.{ 1, 15 } },
        .{ .op = .set_story, .operands = &.{ 22, 64 } },
        .{ .op = .transfer, .operands = &.{ 1, 31, 33 } },
    } },
    // Recruitment and party changes.
    .{ .scene = .gregminster_muster, .opening = &.{ 9, 42, 64, 50, 128, 0, 20, 5, 50, 0, 0, 20, 5 }, .cues = &.{
        .{ .op = .party_join, .operands = &.{ 255, 17 } },
        .{ .op = .inventory_edit, .operands = &.{ 0, 17 } },
        .{ .op = .set_story, .operands = &.{ 25, 1 } },
    } },
    .{ .scene = .kimberly_letter, .opening = &.{ 9, 195, 4, 16, 23, 16, 17, 128, 0 }, .cues = &.{
        .{ .op = .speaker, .operands = &.{ 0, 45 } },
        .{ .op = .item_award, .operands = &.{ 0, 45, 16 } },
        .{ .op = .recruit, .operands = &.{ 255, 45 } },
    } },
    .{ .scene = .palace_recruit_debug, .opening = &.{ 69, 0, 69, 1, 69, 2 }, .cues = &.{
        .{ .op = .recruit, .operands = &.{107} },
        .{ .op = .item_award, .operands = &.{ 0, 8, 95 } },
    } },
    .{ .scene = .seek_farewell, .opening = &.{ 65, 104, 9, 207, 16 }, .cues = &.{
        .{ .op = .recruit, .operands = &.{ 255, 7 } },
        .{ .op = .inventory_edit, .operands = &.{ 0, 29 } },
        .{ .op = .item_award, .operands = &.{ 1, 29, 1 } },
    } },
    .{ .scene = .scouting_recruit, .opening = &.{ 11, 8, 18, 0, 91 }, .cues = &.{
        .{ .op = .speaker, .operands = &.{ 0, 91 } },
        .{ .op = .recruit, .operands = &.{91} },
        .{ .op = .item_award, .operands = &.{ 0, 91, 20 } },
    } },
    .{ .scene = .kirov_recruit, .opening = &.{ 11, 39, 18, 0, 103 }, .cues = &.{
        .{ .op = .set_story, .operands = &.{ 162, 128 } },
        .{ .op = .speaker, .operands = &.{ 0, 103 } },
        .{ .op = .recruit, .operands = &.{103} },
    } },
    .{ .scene = .bandit_intro, .opening = &.{ 16, 47, 82, 59, 4, 8, 2, 1, 35 }, .cues = &.{
        .{ .op = .speaker, .operands = &.{ 1, 1 } },
        .{ .op = .set_story, .operands = &.{ 6, 16 } },
        .{ .op = .party_leave, .operands = &.{35} },
    } },
    .{ .scene = .krin_departure, .opening = &.{ 16, 50, 17, 17, 128, 0, 17, 0, 2, 59, 2, 8, 15 }, .cues = &.{
        .{ .op = .speaker, .operands = &.{ 0, 15 } },
        .{ .op = .party_leave, .operands = &.{15} },
        .{ .op = .set_story, .operands = &.{ 45, 2 } },
    } },
    // Story edits.
    .{ .scene = .palace_war, .opening = &.{ 65, 242, 42, 58, 9, 58, 10 }, .cues = &.{
        .{ .op = .speaker, .operands = &.{ 1, 122 } },
        .{ .op = .set_story, .operands = &.{ 33, 16 } },
        .{ .op = .battle, .operands = &.{ 255, 8 } },
    } },
    .{ .scene = .palace_debrief, .opening = &.{ 11, 6, 18, 0, 122, 28, 0, 0, 16 }, .cues = &.{
        .{ .op = .speaker, .operands = &.{ 1, 157 } },
        .{ .op = .dialogue_page, .operands = &.{ 1, 0, 18 } },
        .{ .op = .set_story, .operands = &.{ 33, 32 } },
    } },
    .{ .scene = .kouan_exterior, .opening = &.{ 16, 12, 53, 17, 128, 0, 17, 2, 2, 11, 2, 18, 0, 44 }, .cues = &.{
        .{ .op = .speaker, .operands = &.{ 0, 44 } },
        .{ .op = .dialogue_page, .operands = &.{ 0, 0, 2 } },
        .{ .op = .set_story, .operands = &.{ 13, 1 } },
    } },
    .{ .scene = .kouan_exterior, .opening = &.{ 8, 0, 20, 65, 89, 11, 4, 18, 0, 30, 28, 0, 0, 79 }, .cues = &.{
        .{ .op = .speaker, .operands = &.{ 0, 30 } },
        .{ .op = .dialogue_page, .operands = &.{ 0, 0, 81 } },
        .{ .op = .set_story, .operands = &.{ 13, 128 } },
    } },
    .{ .scene = .kouan_guard_scene, .opening = &.{ 8, 0, 10, 23, 6 }, .cues = &.{
        .{ .op = .speaker, .operands = &.{ 0, 30 } },
        .{ .op = .dialogue_page, .operands = &.{ 0, 0, 83 } },
        .{ .op = .set_story, .operands = &.{ 14, 1 } },
    } },
    .{ .scene = .kouan_rescue, .opening = &.{ 16, 21, 15, 17, 128, 3, 17, 8, 1 }, .cues = &.{
        .{ .op = .set_story, .operands = &.{ 14, 2 } },
        .{ .op = .inventory_edit, .operands = &.{ 0, 30 } },
        .{ .op = .battle, .operands = &.{1} },
    } },
    .{ .scene = .seek_rescue, .opening = &.{ 48, 7, 128, 1, 255, 7, 128, 2, 255, 49, 59, 3, 8, 21 }, .cues = &.{
        .{ .op = .set_story, .operands = &.{ 207, 8 } },
        .{ .op = .speaker, .operands = &.{ 0, 29 } },
        .{ .op = .dialogue_page, .operands = &.{ 0, 1, 19 } },
    } },
    .{ .scene = .kirov_cups, .opening = &.{ 11, 39, 18, 0, 103 }, .cues = &.{
        .{ .op = .dialogue_page, .operands = &.{ 0, 3, 11 } },
        .{ .op = .set_story, .operands = &.{ 162, 32 } },
        .{ .op = .battle, .operands = &.{ 255, 11 } },
    } },
    .{ .scene = .manor_intro, .opening = &.{ 65, 83, 7, 3, 1, 23 }, .cues = &.{
        .{ .op = .set_story, .operands = &.{ 0, 32 } },
        .{ .op = .speaker, .operands = &.{ 1, 2 } },
        .{ .op = .dialogue_page, .operands = &.{ 1, 0, 4 } },
    } },
    .{ .scene = .manor_ted_join, .opening = &.{ 6, 1, 4, 1, 6, 11, 4 }, .cues = &.{
        .{ .op = .speaker, .operands = &.{ 0, 108 } },
        .{ .op = .dialogue_page, .operands = &.{ 0, 0, 47 } },
        .{ .op = .set_story, .operands = &.{ 1, 64 } },
    } },
    .{ .scene = .manor_reposition, .opening = &.{ 10, 10, 23, 4, 18, 1, 108 }, .cues = &.{
        .{ .op = .speaker, .operands = &.{ 1, 1 } },
        .{ .op = .dialogue_page, .operands = &.{ 1, 2, 53 } },
        .{ .op = .set_story, .operands = &.{ 5, 4 } },
    } },
    .{ .scene = .manor_reply, .opening = &.{ 6, 2, 2, 2, 6, 128, 0, 6 }, .cues = &.{
        .{ .op = .speaker, .operands = &.{ 0, 1 } },
        .{ .op = .dialogue_page, .operands = &.{ 0, 0, 8 } },
        .{ .op = .set_story, .operands = &.{ 1, 2 } },
    } },
    .{ .scene = .gallery_rehearsal, .opening = &.{ 16, 42, 44, 17, 128, 3, 59, 3, 8, 15, 23 }, .cues = &.{
        .{ .op = .speaker, .operands = &.{ 0, 15 } },
        .{ .op = .dialogue_page, .operands = &.{ 0, 0, 54 } },
        .{ .op = .set_story, .operands = &.{ 35, 1 } },
    } },
    .{ .scene = .entrance_party, .opening = &.{ 16, 22, 21, 17, 128, 2, 59, 5, 8, 2, 1, 35, 109 }, .cues = &.{
        .{ .op = .speaker, .operands = &.{ 0, 109 } },
        .{ .op = .dialogue_page, .operands = &.{ 0, 0, 2 } },
        .{ .op = .set_story, .operands = &.{ 8, 2 } },
    } },
    .{ .scene = .inn_early_reply, .opening = &.{ 23, 0, 18, 1, 46, 28, 1, 4, 0 }, .cues = &.{
        .{ .op = .speaker, .operands = &.{ 0, 2 } },
        .{ .op = .dialogue_page, .operands = &.{ 0, 4, 1 } },
        .{ .op = .set_story, .operands = &.{ 5, 128 } },
    } },
    .{ .scene = .forest_gate, .opening = &.{ 59, 3, 8, 2, 4, 54, 51, 17, 65, 0, 23, 65 }, .cues = &.{
        .{ .op = .speaker, .operands = &.{ 1, 4 } },
        .{ .op = .dialogue_page, .operands = &.{ 1, 0, 11 } },
        .{ .op = .set_story, .operands = &.{ 46, 128 } },
    } },
    .{ .scene = .astral_reward, .opening = &.{ 10, 10, 10, 8, 8, 2, 102, 11, 0, 18, 0, 118 }, .cues = &.{
        .{ .op = .speaker, .operands = &.{ 0, 118 } },
        .{ .op = .dialogue_page, .operands = &.{ 0, 0, 71 } },
        .{ .op = .set_story, .operands = &.{ 2, 4 } },
    } },
    .{ .scene = .pannu_search, .opening = &.{ 48, 7, 0, 1, 31, 7, 0, 2, 31, 7, 1, 1, 31 }, .cues = &.{
        .{ .op = .speaker, .operands = &.{ 0, 36 } },
        .{ .op = .dialogue_page, .operands = &.{ 1, 0, 3 } },
        .{ .op = .set_story, .operands = &.{ 17, 32 } },
    } },
    .{ .scene = .shasarazade_watch, .opening = &.{ 16, 31, 30, 11, 2, 28, 0, 0, 0, 2, 12, 50, 128, 6 }, .cues = &.{
        .{ .op = .begin_setup, .operands = &.{} },
        .{ .op = .end_setup, .operands = &.{} },
        .{ .op = .set_story, .operands = &.{ 22, 32 } },
    } },
    .{ .scene = .seika_entrance, .opening = &.{ 16, 48, 38, 17, 128, 2, 59, 4, 8, 2, 1, 35 }, .cues = &.{
        .{ .op = .speaker, .operands = &.{ 1, 1 } },
        .{ .op = .dialogue_page, .operands = &.{ 1, 0, 13 } },
        .{ .op = .set_story, .operands = &.{ 10, 128 } },
    } },
    .{ .scene = .seika_reunion, .opening = &.{ 16, 42, 41, 17, 128, 0, 17, 4, 2 }, .cues = &.{
        .{ .op = .speaker, .operands = &.{ 0, 27 } },
        .{ .op = .dialogue_page, .operands = &.{ 0, 0, 7 } },
        .{ .op = .set_story, .operands = &.{ 10, 32 } },
    } },
    // Replies and staging.
    .{ .scene = .kouan_exterior, .opening = &.{ 17, 128, 0, 0, 0, 10, 10, 10, 1 }, .cues = &.{
        .{ .op = .dialogue_box, .operands = &.{ 0, 0 } },
    } },
    .{ .scene = .kouan_exterior, .opening = &.{ 23, 0, 28, 1, 0, 127, 2, 24, 50, 128 }, .cues = &.{
        .{ .op = .actor_track_batch, .operands = &.{ 128, 2, 3, 5 } },
    } },
    .{ .scene = .village_return, .opening = &.{ 9, 205, 16, 66, 17 }, .cues = &.{
        .{ .op = .speaker, .operands = &.{ 0, 35 } },
        .{ .op = .dialogue_page, .operands = &.{ 0, 1, 23 } },
        .{ .op = .main_request, .operands = &.{53} },
    } },
    .{ .scene = .castle_staging, .opening = &.{ 9, 214, 4, 16, 19, 45 }, .cues = &.{
        .{ .op = .cast, .operands = &.{ 2, 8, 35 } },
        .{ .op = .overlay_callback, .operands = &.{ 8, 60, 1 } },
        .{ .op = .speaker, .operands = &.{ 0, 35 } },
        .{ .op = .dialogue_page, .operands = &.{ 0, 0, 5 } },
    } },
    .{ .scene = .castle_battle, .opening = &.{ 65, 86, 9, 214, 8 }, .cues = &.{
        .{ .op = .speaker, .operands = &.{ 1, 10 } },
        .{ .op = .dialogue_page, .operands = &.{ 1, 0, 12 } },
        .{ .op = .battle, .operands = &.{0} },
    } },
    .{ .scene = .castle_aftermath, .opening = &.{ 65, 76, 9, 214, 32 }, .cues = &.{
        .{ .op = .speaker, .operands = &.{ 0, 35 } },
        .{ .op = .dialogue_page, .operands = &.{ 0, 0, 15 } },
        .{ .op = .main_request, .operands = &.{79} },
    } },
    .{ .scene = .late_village_arrival, .opening = &.{ 65, 89, 9, 213, 1 }, .cues = &.{
        .{ .op = .overlay_callback, .operands = &.{ 7, 1, 1, 1, 4 } },
        .{ .op = .speaker, .operands = &.{ 0, 1 } },
        .{ .op = .dialogue_page, .operands = &.{ 0, 0, 62 } },
    } },
    .{ .scene = .late_village_reply, .opening = &.{ 65, 150, 0, 0, 10, 11, 12, 1 }, .cues = &.{
        .{ .op = .dialogue_page, .operands = &.{ 0, 0, 80 } },
        .{ .op = .hero_alignment, .operands = &.{ 56, 49 } },
    } },
    .{ .scene = .tigerwolf_terrace, .opening = &.{ 9, 210, 1, 9, 210, 2, 61 }, .cues = &.{
        .{ .op = .overlay_callback, .operands = &.{ 11, 1, 128, 0 } },
        .{ .op = .speaker, .operands = &.{ 0, 19 } },
        .{ .op = .dialogue_page, .operands = &.{ 0, 0, 3 } },
    } },
    .{ .scene = .tigerwolf_meeting, .opening = &.{ 9, 210, 4, 16, 32, 23 }, .cues = &.{
        .{ .op = .overlay_callback, .operands = &.{ 5, 40, 25, 1, 128, 1, 0 } },
        .{ .op = .speaker, .operands = &.{ 0, 19 } },
        .{ .op = .dialogue_page, .operands = &.{ 0, 0, 16 } },
    } },
    .{ .scene = .seek_scenery, .opening = &.{ 48, 15, 0, 64, 254, 3, 31, 34 }, .cues = &.{
        .{ .op = .begin_setup, .operands = &.{} },
        .{ .op = .scenery_edit, .operands = &.{ 254, 0, 31, 34 } },
        .{ .op = .end_setup, .operands = &.{} },
    } },
    .{ .scene = .seek_scenery, .opening = &.{ 48, 15, 1, 64, 254, 16, 27, 47 }, .cues = &.{
        .{ .op = .begin_setup, .operands = &.{} },
        .{ .op = .scenery_edit, .operands = &.{ 254, 1, 27, 47 } },
        .{ .op = .end_setup, .operands = &.{} },
    } },
    .{ .scene = .seek_scenery, .opening = &.{ 48, 15, 2, 64, 254, 8, 11, 46 }, .cues = &.{
        .{ .op = .begin_setup, .operands = &.{} },
        .{ .op = .scenery_edit, .operands = &.{ 254, 2, 11, 46 } },
        .{ .op = .end_setup, .operands = &.{} },
    } },
    .{ .scene = .castle_rescue_battle, .opening = &.{ 9, 206, 2, 16, 39, 45 }, .cues = &.{
        .{ .op = .speaker, .operands = &.{ 0, 121 } },
        .{ .op = .dialogue_page, .operands = &.{ 0, 0, 44 } },
        .{ .op = .battle, .operands = &.{0} },
    } },
    .{ .scene = .castle_rescue_reply, .opening = &.{ 9, 206, 16, 59, 4 }, .cues = &.{
        .{ .op = .overlay_callback, .operands = &.{ 16, 0, 255, 5 } },
        .{ .op = .speaker, .operands = &.{ 1, 35 } },
        .{ .op = .dialogue_page, .operands = &.{ 1, 0, 62 } },
    } },
    .{ .scene = .castle_rescue_exit_warning, .opening = &.{ 65, 40, 16, 38, 38, 17, 128, 2 }, .cues = &.{
        .{ .op = .hero_alignment, .operands = &.{ 39, 38 } },
        .{ .op = .speaker, .operands = &.{ 0, 8 } },
        .{ .op = .dialogue_page, .operands = &.{ 0, 0, 130 } },
    } },
    .{ .scene = .siege_arrival, .opening = &.{ 9, 211, 1, 7, 128, 1, 254 }, .cues = &.{
        .{ .op = .overlay_callback, .operands = &.{9} },
        .{ .op = .speaker, .operands = &.{ 0, 35 } },
        .{ .op = .dialogue_page, .operands = &.{ 0, 0, 3 } },
    } },
    .{ .scene = .siege_greeting, .opening = &.{ 9, 211, 2, 17, 128, 0 }, .cues = &.{
        .{ .op = .overlay_callback, .operands = &.{ 5, 40, 25, 1, 3, 1, 0 } },
        .{ .op = .actor_track_batch, .operands = &.{ 3, 4, 2, 0, 8, 5 } },
        .{ .op = .actor_parameter, .operands = &.{ 3, 2, 31 } },
    } },
    .{ .scene = .siege_actor_move, .opening = &.{ 9, 211, 4, 50, 3, 4 }, .cues = &.{
        .{ .op = .actor_track_batch, .operands = &.{ 3, 4, 4, 3, 4, 2, 10, 3, 2, 2, 12, 5 } },
        .{ .op = .actor_parameter, .operands = &.{ 3, 2, 57 } },
    } },
    .{ .scene = .siege_briefing, .opening = &.{ 9, 211, 16, 16, 46, 32 }, .cues = &.{
        .{ .op = .speaker, .operands = &.{ 0, 108 } },
        .{ .op = .dialogue_page, .operands = &.{ 0, 0, 21 } },
        .{ .op = .actor_parameter, .operands = &.{ 3, 2, 254 } },
    } },
    .{ .scene = .scouting_battle, .opening = &.{ 9, 198, 4, 17, 0, 1 }, .cues = &.{
        .{ .op = .speaker, .operands = &.{ 0, 17 } },
        .{ .op = .dialogue_page, .operands = &.{ 0, 0, 27 } },
        .{ .op = .battle, .operands = &.{ 255, 2 } },
    } },
    .{ .scene = .scouting_block, .opening = &.{ 50, 6, 2, 3, 1, 0, 5 }, .cues = &.{
        .{ .op = .dialogue_page, .operands = &.{ 1, 0, 26 } },
        .{ .op = .actor_track_batch, .operands = &.{ 7, 2, 3, 0, 0, 5 } },
    } },
    .{ .scene = .qlon_orders, .opening = &.{ 9, 197, 4, 69, 255, 75 }, .cues = &.{
        .{ .op = .speaker, .operands = &.{ 0, 27 } },
        .{ .op = .dialogue_page, .operands = &.{ 0, 0, 45 } },
        .{ .op = .main_request, .operands = &.{7} },
    } },
    .{ .scene = .lorimar_followup, .opening = &.{ 9, 202, 4, 11, 5 }, .cues = &.{
        .{ .op = .speaker, .operands = &.{ 1, 27 } },
        .{ .op = .dialogue_page, .operands = &.{ 1, 0, 17 } },
        .{ .op = .end_setup, .operands = &.{} },
    } },
    .{ .scene = .kirov_battle, .opening = &.{ 65, 78, 9, 203, 64 }, .cues = &.{
        .{ .op = .speaker, .operands = &.{ 0, 1 } },
        .{ .op = .dialogue_page, .operands = &.{ 0, 1, 9 } },
        .{ .op = .battle, .operands = &.{0} },
    } },
    .{ .scene = .kirov_meeting, .opening = &.{ 9, 204, 1, 16, 42, 63 }, .cues = &.{
        .{ .op = .speaker, .operands = &.{ 0, 140 } },
        .{ .op = .dialogue_page, .operands = &.{ 0, 2, 11 } },
        .{ .op = .hero_alignment, .operands = &.{ 38, 62 } },
    } },
    .{ .scene = .manor_party_join, .opening = &.{ 9, 1, 32, 11, 1, 18, 0, 6 }, .cues = &.{
        .{ .op = .main_request, .operands = &.{150} },
        .{ .op = .speaker, .operands = &.{ 0, 1 } },
        .{ .op = .dialogue_page, .operands = &.{ 0, 0, 47 } },
    } },
    .{ .scene = .entrance_reply, .opening = &.{ 11, 128, 4, 0, 3, 2, 12, 70, 10, 5 }, .cues = &.{
        .{ .op = .hero_alignment, .operands = &.{ 19, 35 } },
        .{ .op = .speaker, .operands = &.{ 0, 53 } },
        .{ .op = .dialogue_box, .operands = &.{ 0, 4 } },
    } },
    .{ .scene = .soniere_entrance, .opening = &.{ 17, 128, 0, 50, 0, 1, 2, 5, 50, 1, 3, 2, 5, 51 }, .cues = &.{
        .{ .op = .dialogue_page, .operands = &.{ 1, 0, 33 } },
        .{ .op = .hero_alignment, .operands = &.{ 39, 22 } },
        .{ .op = .actor_track_batch, .operands = &.{ 0, 3, 2, 5 } },
    } },
    .{ .scene = .soniere_entrance_reply, .opening = &.{ 9, 196, 1, 17, 128, 0, 50, 0, 1, 2, 5, 50, 1, 3 }, .cues = &.{
        .{ .op = .speaker, .operands = &.{ 0, 35 } },
        .{ .op = .dialogue_page, .operands = &.{ 1, 0, 2 } },
        .{ .op = .actor_track_batch, .operands = &.{ 0, 3, 2, 5 } },
    } },
    .{ .scene = .kalekka_watch, .opening = &.{ 65, 105, 9, 205, 8, 17, 128, 0 }, .cues = &.{
        .{ .op = .cast, .operands = &.{ 3, 8, 35, 1 } },
        .{ .op = .speaker, .operands = &.{ 0, 1 } },
        .{ .op = .dialogue_page, .operands = &.{ 0, 1, 8 } },
    } },
    .{ .scene = .kalekka_watch, .opening = &.{ 65, 105, 9, 205, 8, 17, 128, 0 }, .cues = &.{
        .{ .op = .cast, .operands = &.{ 3, 8, 35, 1 } },
        .{ .op = .speaker, .operands = &.{ 0, 35 } },
        .{ .op = .dialogue_page, .operands = &.{ 0, 1, 9 } },
    } },
    .{ .scene = .capital_patrol_warning, .opening = &.{ 52, 1, 17, 255, 0, 0, 50, 64 }, .cues = &.{
        .{ .op = .speaker, .operands = &.{ 1, 17 } },
        .{ .op = .dialogue_page, .operands = &.{ 1, 0, 93 } },
        .{ .op = .actor_track_batch, .operands = &.{ 128, 2, 4, 5 } },
    } },
};

fn identifyScript(allocator: std.mem.Allocator, data: []const u8, start: usize) !?Scene {
    var graph: ?region.FieldGraph = null;
    defer if (graph) |decoded| decoded.deinit(allocator);
    var shape: script_match.Shape = undefined;
    for (&scripts) |*rule| {
        if (!std.mem.startsWith(u8, data[start..], rule.opening)) continue;
        if (graph == null) {
            graph = region.fieldGraph(allocator, data, start, 512) catch |err| {
                if (err == error.OutOfMemory) return err;
                return null;
            };
            shape = script_match.Shape.inspect(graph.?);
        }
        if (std.meta.eql(shape, rule.shape) and script_match.containsInOrder(graph.?, rule.cues)) return rule.scene;
    }
    return null;
}

fn identifyLiteral(raw: []const u8) ?Scene {
    for ([_]u8{ 0, 1 }, [_]u8{ 31, 23 }, [_]u8{ 6, 46 }) |facing, x, y| {
        if (std.mem.startsWith(u8, raw, &.{ 9, 0xD2, 1, 0x3D, 0x0B, 1, 0x80, facing, 0x30, 7, 0x80, 1, x, 7, 0x80, 2, y, 7, facing, 1, 0xFE, 7, facing, 2, 0xFE, 0x31, 0xFD })) return .tigerwolf_entry;
    }
    if (std.mem.startsWith(u8, raw, &.{ 0x29, 0xD2, 1, 0x3D, 0x0C, 0x80, 0, 0x3D, 0x0B, 0, 0x80, 0, 3, 0, 23, 52, 0xFD }) or
        std.mem.startsWith(u8, raw, &.{ 0x29, 0xD2, 1, 0x3D, 0x0C, 0x80, 2, 0x3D, 0x0B, 0, 0x80, 0, 3, 1, 0xFE, 0xFE, 0xFD })) return .tigerwolf_door;
    if (std.mem.startsWith(u8, raw, &.{ 0x0B, 0x80, 0x12, 0, 19, 0x1C, 0, 0 }) and raw.len >= 18 and
        (raw[8] == 24 or raw[8] == 26) and
        std.mem.eql(u8, raw[9..18], &.{ 2, 0x0C, 0x32, 0x80, 0, 1, 5, 0x33, 0xFD })) return .tigerwolf_warning;
    if (std.mem.startsWith(u8, raw, &.{ 0, 0, 10, 10, 12, 1, 0x1C, 0, 0, 0x4D, 2, 1, 0, 0x46, 0xFD })) return .siege_blocked_exit;
    if (std.mem.startsWith(u8, raw, &.{ 9, 0xC4, 8, 0x10, 13, 58, 0x11, 0x80, 1, 0x40, 0xFE, 1, 14, 56, 0x0F, 0, 0x0A, 10, 0x41, 0xA6, 0x40, 0xFE, 3, 4, 48, 0x0F, 2, 0x10, 9, 57, 0xFD })) return .soniere_open;
    if (std.mem.startsWith(u8, raw, &.{ 0x29, 0xC4, 8, 0x10, 10, 58, 0x10, 13, 58, 0x11, 0x80, 1, 0x40, 0xFE, 0, 14, 56, 0x0F, 1, 0x0A, 10, 0x41, 0xA6, 0x40, 0xFE, 2, 4, 48, 0x0F, 3, 0x0A, 5, 0xFD })) return .soniere_close;
    if (std.mem.startsWith(u8, raw, &.{ 0x41, 0x32, 3, 0, 39, 19, 0xFD })) return .soniere_door;
    if (std.mem.startsWith(u8, raw, &.{ 0x29, 0xCE, 0x20, 9, 0xDD, 0x80, 0x41, 0x18, 0x42, 0x14, 3, 0xFC, 2, 1, 31, 58, 0xFD })) return .warriors_return;
    if (std.mem.startsWith(u8, raw, &.{ 0x11, 0x80, 0, 0x0E, 0x0A, 5, 3 })) {
        for ([_][4]u8{ .{ 1, 17, 50, 0xFD }, .{ 2, 23, 35, 0xFD }, .{ 3, 17, 34, 0xFD }, .{ 5, 23, 34, 0xFD } }) |exit|
            if (std.mem.startsWith(u8, raw[7..], &exit)) return .kirov_exit;
    }
    if (std.mem.startsWith(u8, raw, &.{ 0x41, 0x2C, 3, 0, 131, 46, 0xFD }) or
        std.mem.startsWith(u8, raw, &.{ 0x41, 0x75, 3, 2, 19, 33, 0xFD }) or
        std.mem.startsWith(u8, raw, &.{ 0x41, 0x75, 3, 2, 27, 33, 0xFD })) return .manor_leave;
    if (std.mem.startsWith(u8, raw, &.{ 0, 0, 10, 10, 10, 1, 4, 0, 9, 2, 1, 0, 0xFD })) return .entrance_warning;
    if (std.mem.startsWith(u8, raw, &.{ 0x11, 1, 3, 0x17, 1, 0x12, 1, 2, 0x1C, 1, 4, 4, 2, 0x18, 9, 6, 1, 0xFD })) return .inn_hall_reply;
    if (raw.len >= 13 and std.mem.startsWith(u8, raw, &.{ 0x11, 0x80, 0, 0x0E, 0x0A, 2, 0x41 }) and
        (raw[7] == 6 or raw[7] == 0x59) and std.mem.startsWith(u8, raw[8..], &.{ 3, 2, 31, 40, 0xFD })) return .bandit_door;
    return null;
}

pub fn earlyManorProjection(scene: ?Scene) bool {
    return switch (scene orelse return false) {
        .manor_rune,
        .manor_intro,
        .manor_ted_join,
        .manor_party_join,
        .manor_ted_choice,
        .manor_leave,
        .manor_reposition,
        .manor_departure,
        .manor_reply,
        => true,
        else => false,
    };
}

pub fn kirovProjection(scene: ?Scene) bool {
    return switch (scene orelse return false) {
        .kirov_arrival, .kirov_battle, .kirov_departure, .kirov_meeting, .kirov_recruit, .kirov_cups, .kirov_exit => true,
        else => false,
    };
}

pub fn warriorsProjection(scene: ?Scene) bool {
    return scene == .warriors_hix or scene == .warriors_tengaar or scene == .warriors_reply or scene == .warriors_return;
}

pub fn lorimarProjection(scene: ?Scene) bool {
    return scene == .lorimar_gate or scene == .lorimar_reply;
}

pub fn qlonProjection(scene: ?Scene) bool {
    return scene == .qlon_release or scene == .qlon_orders or scene == .qlon_reply or scene == .qlon_exit;
}

pub fn fortressProjection(scene: ?Scene) bool {
    return switch (scene orelse return false) {
        .fortress_search, .fortress_search_reply, .fortress_flight, .fortress_leave, .fortress_recruit => true,
        else => false,
    };
}

pub fn moraviaRecruit(scene: ?Scene) bool {
    return scene == .moravia_kessler or scene == .moravia_ledon;
}

pub fn siegeProjection(scene: ?Scene) bool {
    return switch (scene orelse return false) {
        .siege_arrival, .siege_greeting, .siege_actor_move, .siege_choice, .siege_briefing, .siege_departure, .siege_blocked_exit => true,
        else => false,
    };
}

pub fn manorRuneResidentPlacement(scene: ?Scene, operands: []const u8) bool {
    // The rune scene repositions the same three mansion residents as the ambush.
    return scene == .manor_rune and operands.len == 3 and operands[0] < 3 and
        (operands[1] == 1 or operands[1] == 2);
}

// Gregminster's closed-door line uses this complete straight-line presentation.
pub fn fixedBoxReply(graph: region.FieldGraph) bool {
    const rows = graph.instructions;
    if (rows.len != 6) return false;
    const ops = [_]u8{ 0x11, 0x00, 0x1C, 0x02, 0x01, 0xFD };
    for (rows, ops) |instruction, op| if (instruction.row.op != op) return false;
    const message = rows[2].row.operands;
    return std.mem.eql(u8, rows[0].row.operands, &.{ 0x80, 0 }) and
        std.mem.eql(u8, rows[1].row.operands, &.{ 0, 10, 10, 10, 1 }) and
        message.len == 3 and message[0] == 0 and std.mem.eql(u8, rows[4].row.operands, &.{0});
}

test "fixed box reply follows relocated message operands and keeps the input wait" {
    var source = [_]u8{ 0x11, 0x80, 0, 0, 0, 10, 10, 10, 1, 0x1C, 0, 3, 97, 2, 1, 0, 0xFD };
    const graph = try region.fieldGraph(std.testing.allocator, &source, 0, 8);
    defer graph.deinit(std.testing.allocator);
    try std.testing.expect(fixedBoxReply(graph));
    source[10] = 1;
    try std.testing.expect(!fixedBoxReply(graph));
    source[10] = 0;
    source[13] = 0x31;
    const changed = try region.fieldGraph(std.testing.allocator, &source, 0, 8);
    defer changed.deinit(std.testing.allocator);
    try std.testing.expect(!fixedBoxReply(changed));
}

pub fn sourceOnly(scene: Scene, instruction: region.FieldInstruction) bool {
    if (scene == .milich_town_choice or scene == .milich_town_reply) return switch (instruction.row.op) {
        0, 0x11, 0x32, 0x33, 0x3A => true,
        else => false,
    };
    if (scene == .mina_departure) return switch (instruction.row.op) {
        0x32, 0x33, 0x41 => true,
        else => false,
    };
    if (scene == .mina_dance) return switch (instruction.row.op) {
        0, 0x11, 0x26, 0x30...0x33, 0x37, 0x38, 0x3A, 0x41, 0x4D => true,
        else => false,
    };
    if (scene == .fixed_box_reply) return instruction.row.op == 0x11 or instruction.row.op == 0;
    if (scene == .gregminster_muster or scene == .gregminster_muster_reply) return switch (instruction.row.op) {
        0, 0x11, 0x32, 0x33, 0x3A => true,
        else => false,
    };
    if (scene == .kimberly_letter) return switch (instruction.row.op) {
        // Keep the fixed-box text, but use the legacy ordinary box
        // presentation rather than the source's temporary setup.
        0, 0x11, 0x30...0x33, 0x36...0x39, 0x3B, 0x41, 0x4D => true,
        0x45 => std.mem.eql(u8, instruction.row.operands, &.{ 0xFF, 45 }),
        else => false,
    };
    if (scene == .palace_war or scene == .palace_war_prelude) return switch (instruction.row.op) {
        0x11, 0x2A, 0x2B, 0x32, 0x33, 0x3A, 0x41, 0x48 => true,
        else => false,
    };
    if (scene == .palace_debrief) return switch (instruction.row.op) {
        // These exact ordinary streams retain dialogue, explicit delays and
        // progression, not the source cast tracks, facing, pan or request.
        8, 0x11, 0x32, 0x33, 0x41 => true,
        else => false,
    };
    if (scene == .kouan_exterior) return switch (instruction.row.op) {
        // This projection has no constructor for the scenery object
        // created by the original Krin approach's 0D request.
        0, 8, 0x0D, 0x11, 0x2A, 0x2B, 0x32, 0x33, 0x34, 0x39, 0x3A, 0x41, 0x48 => true,
        else => false,
    };
    if (scene == .kouan_guard_scene) return switch (instruction.row.op) {
        8, 0x11, 0x2A, 0x2B, 0x32, 0x33, 0x3A, 0x41, 0x48 => true,
        else => false,
    };
    if (scene == .kouan_rescue) return switch (instruction.row.op) {
        0, 0x11, 0x1F, 0x32, 0x33, 0x3A, 0x41, 0x42, 0x4A => true,
        else => false,
    };
    if (scene == .seika_entrance or scene == .seika_reunion) return switch (instruction.row.op) {
        7, 0x11, 0x32, 0x33, 0x34, 0x39, 0x3A, 0x3B, 0x41 => true,
        else => false,
    };
    if (scene == .shasarazade_entry or scene == .shasarazade_watch) return switch (instruction.row.op) {
        7, 0x11, 0x30...0x34, 0x39, 0x3A, 0x3B => true,
        else => false,
    };
    if (scene == .kalekka_watch) return switch (instruction.row.op) {
        0x11, 0x33, 0x36...0x38, 0x3B, 0x41 => true,
        else => false,
    };
    if (scene == .soniere_entrance or scene == .soniere_entrance_reply) return switch (instruction.row.op) {
        0x11, 0x32, 0x33 => true,
        else => false,
    };
    if (scene == .final_court_council) return switch (instruction.row.op) {
        8, 0x11 => true, // The legacy packet retains the dialogue and delays, not the pan/facing.
        else => false,
    };
    if (scene == .final_court_departure) return switch (instruction.row.op) {
        0x42, 0x4D => true, // Scene mode and actor motion effects are source-only here.
        else => false,
    };
    if (scene == .pannu_search or scene == .pannu_greeting or scene == .pannu_departure) return switch (instruction.row.op) {
        7, 8, 0x11, 0x30...0x34, 0x36...0x3B, 0x41 => true,
        else => false,
    };
    if (scene == .krin_departure) return switch (instruction.row.op) {
        0x11, 0x32, 0x33, 0x34, 0x39, 0x3B => true,
        else => false,
    };
    if (scene == .manor_escort) return switch (instruction.row.op) {
        7, 8, 0x2A, 0x32, 0x33, 0x3A, 0x41, 0x4D, 0x4F => true,
        else => false,
    };
    if (scene == .astral_reward) return switch (instruction.row.op) {
        0, 6, 8, 0x41 => true,
        else => false,
    };
    if (scene == .late_toran_departure) return switch (instruction.row.op) {
        7, 0x11, 0x3A, 0x41, 0x42, 0x4D => true,
        else => false,
    };
    if (scene == .forest_gate or scene == .capital_patrol_warning) return switch (instruction.row.op) {
        0x11, 0x32, 0x33, 0x34, 0x36, 0x37, 0x38, 0x39, 0x3B => true,
        else => false,
    };
    if (scene == .inn_early_reply or scene == .inn_hall_reply) return switch (instruction.row.op) {
        0x11, 0x32, 0x33, 0x3A => true,
        else => false,
    };
    if (scene == .bandit_intro or scene == .bandit_door) return switch (instruction.row.op) {
        0x0E, 0x11, 0x32, 0x33, 0x34, 0x39, 0x3B, 0x41 => true,
        else => false,
    };
    if (scene == .dock_transfer or scene == .dock_transfer_mode) return instruction.row.op == 0x11 or instruction.row.op == 0x41;
    if (scene == .castle_council_transfer) return switch (instruction.row.op) {
        0x32, 0x33, 0x41, 0x42 => true,
        else => false,
    };
    if (scene == .castle_founding) return switch (instruction.row.op) {
        7, 8, 0x11, 0x30, 0x31, 0x32, 0x33, 0x3A, 0x41, 0x4F => true,
        else => false,
    };
    if (scene == .entrance_warning) return instruction.row.op == 0;
    if (scene == .entrance_party or scene == .entrance_reply) return switch (instruction.row.op) {
        0x11, 0x32, 0x33, 0x34, 0x39, 0x3B => true,
        else => false,
    };
    if (scene == .gallery_rehearsal) return switch (instruction.row.op) {
        0x11, 0x32, 0x33, 0x34, 0x39, 0x3B, 0x40 => true,
        else => false,
    };
    if (earlyManorProjection(scene)) return switch (instruction.row.op) {
        0, 6, 8, 0x11, 0x26, 0x30, 0x31, 0x32, 0x33, 0x3A, 0x41, 0x4D => true,
        7 => scene != .manor_reposition and !manorRuneResidentPlacement(scene, instruction.row.operands) and
            !(instruction.row.operands.len == 3 and instruction.row.operands[0] == 0x80 and
                (scene == .manor_rune or scene == .manor_ted_choice)),
        0x42 => scene == .manor_departure,
        0x3D => scene == .manor_rune and instruction.callback == .cursor_only and std.mem.eql(u8, instruction.row.operands, &.{ 0, 16, 10, 11 }),
        else => false,
    };
    if (kirovProjection(scene)) return switch (instruction.row.op) {
        7, 8, 0x0E, 0x0F, 0x11, 0x30, 0x31, 0x32, 0x33, 0x36, 0x37, 0x38, 0x3A, 0x3B, 0x41 => true,
        0x3D => scene == .kirov_battle and instruction.callback == .cursor_only,
        else => false,
    };
    if (warriorsProjection(scene)) return switch (instruction.row.op) {
        0, 7, 8, 0x30, 0x31, 0x33, 0x36, 0x37, 0x38, 0x3B, 0x41 => true,
        0x11, 0x32 => scene != .warriors_hix or instruction.row.operands[0] != 0x80,
        0x1F, 0x4A => scene != .warriors_hix,
        0x42 => scene != .warriors_hix or (instruction.row.operands[0] != 5 and instruction.row.operands[0] != 6),
        0x45 => scene == .warriors_tengaar and std.mem.eql(u8, instruction.row.operands, &.{ 0xFF, 35 }),
        0x3D => scene == .warriors_hix and (instruction.callback == .cursor_only or instruction.callback == .party_count),
        else => false,
    };
    if (scene == .lorimar_followup) return switch (instruction.row.op) {
        7, 0x30, 0x31, 0x32, 0x33, 0x41, 0x43 => true,
        else => false,
    };
    if (scene == .lorimar_recruit) return switch (instruction.row.op) {
        0, 0x11, 0x41, 0x4B => true,
        else => false,
    };
    if (lorimarProjection(scene)) return switch (instruction.row.op) {
        0, 7, 8, 0x11, 0x30, 0x31, 0x32, 0x33, 0x3A, 0x41, 0x4D => true,
        0x3D => instruction.callback == .cursor_only or instruction.callback == .story_mask,
        else => false,
    };
    if (qlonProjection(scene)) return switch (instruction.row.op) {
        0, 7, 8, 0x11, 0x30, 0x31, 0x32, 0x33, 0x36, 0x3B, 0x41, 0x4D => true,
        0x45 => scene == .qlon_orders and std.mem.eql(u8, instruction.row.operands, &.{ 0xFF, 75 }),
        0x43 => scene == .qlon_orders and std.mem.eql(u8, instruction.row.operands, &.{ 0xFF, 3 }),
        0x3D => scene == .qlon_release and instruction.callback == .castle_tier,
        else => false,
    };
    if (fortressProjection(scene)) return switch (instruction.row.op) {
        0, 7, 0x11, 0x30, 0x31, 0x32, 0x33, 0x36, 0x37, 0x38, 0x3B, 0x41, 0x42 => true,
        0x47 => scene == .fortress_flight and std.mem.eql(u8, instruction.row.operands, &.{ 0xFF, 9 }),
        0x4A => scene == .fortress_recruit,
        else => false,
    };
    if (scene == .dragon_grass) return switch (instruction.row.op) {
        0, 7, 8, 0x0F, 0x11, 0x30, 0x31, 0x32, 0x33, 0x3A, 0x41, 0x42, 0x4D => true,
        0x3D => instruction.callback == .cursor_only,
        else => false,
    };
    switch (scene) {
        .scouting_battle, .scouting_block => return switch (instruction.row.op) {
            0x11, 0x32, 0x33, 0x41 => true,
            else => false,
        },
        .scouting_order, .scouting_reply => return instruction.row.op == 0x41 or
            (instruction.row.op == 0x43 and std.mem.eql(u8, instruction.row.operands, &.{ 0xFF, 3 })),
        .scouting_recruit, .scouting_growth => return instruction.row.op == 0 or instruction.row.op == 0x3A or instruction.row.op == 0x41,
        else => {},
    }
    if (siegeProjection(scene)) return switch (instruction.row.op) {
        7, 8, 0x11, 0x30, 0x31, 0x32, 0x33, 0x36, 0x37, 0x38, 0x3B, 0x40, 0x41 => true,
        0 => scene == .siege_blocked_exit,
        0x3D => instruction.callback == .cursor_only,
        else => false,
    };
    if (moraviaRecruit(scene)) return switch (instruction.row.op) {
        0, 0x41 => true,
        else => false,
    };
    if (scene == .moravia_gate) return switch (instruction.row.op) {
        7, 0x11, 0x32, 0x33, 0x36, 0x37, 0x38, 0x3B, 0x41 => true,
        else => false,
    };
    if (scene == .castle_rescue_battle or scene == .castle_rescue_reply) {
        switch (instruction.row.op) {
            8, 0x36, 0x37, 0x4D => return true,
            else => {},
        }
    }
    if (scene == .castle_rescue_recruit and (instruction.row.op == 0 or instruction.row.op == 0x3A)) return true;
    return switch (instruction.row.op) {
        7, 0x11, 0x0F, 0x30, 0x31, 0x32, 0x33, 0x40, 0x41 => true,
        0x42 => scene == .village_departure or scene == .village_return or scene == .late_village_choice or scene == .tigerwolf_terrace or scene == .tigerwolf_flight or scene == .castle_battle,
        0x36, 0x37 => scene == .village_return,
        0x38, 0x3B => scene != .village_departure,
        8 => scene == .castle_staging or scene == .late_village_arrival or scene == .tigerwolf_meeting or scene == .tigerwolf_terrace or scene == .tigerwolf_flight or scene == .castle_battle or scene == .seek_rescue,
        0x34 => scene == .castle_staging or scene == .castle_battle or scene == .seek_rescue,
        0x4D => scene == .castle_staging or scene == .tigerwolf_flight or scene == .castle_aftermath,
        0x1A, 0x3A => scene == .tigerwolf_flight,
        0x1B => scene == .tigerwolf_terrace,
        0x26 => scene == .late_village_arrival,
        0 => scene == .late_village_reply or scene == .seek_farewell,
        0x4C => scene == .late_village_reply and instruction.row.operands[0] == 2,
        0x1F, 0x45, 0x4A, 0x4B => scene == .seek_farewell,
        0x3D => instruction.callback == .cursor_only,
        else => false,
    };
}

pub fn omitsInstruction(scene: ?Scene, instruction: region.FieldInstruction, is_target: bool) bool {
    const matched = scene orelse return false;
    if (!sourceOnly(matched, instruction)) return false;
    if (!is_target) return true;
    return switch (matched) {
        .moravia_gate, .scouting_order, .scouting_growth, .dragon_grass, .palace_debrief, .lorimar_followup, .lorimar_recruit => true,
        else => moraviaRecruit(matched) or siegeProjection(matched) or fortressProjection(matched) or
            qlonProjection(matched) or lorimarProjection(matched) or warriorsProjection(matched) or
            kirovProjection(matched) or earlyManorProjection(matched),
    };
}
