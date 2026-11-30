//! Pinned overlay callback scene classifiers and source-only opcode filters.

const std = @import("std");
const identity = @import("../identity.zig");
const region = @import("../region.zig");

pub fn hallDeparture(raw: []const u8) bool {
    return std.mem.startsWith(u8, raw, &.{ 9, 0xD3, 0x80, 0x0B, 5, 0x1C, 0, 0, 0x24, 2, 0x0C, 0x46 });
}

pub const CallbackScene = enum {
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
    gregminster_closed_door,
    milich_town_choice,
    milich_town_reply,
    capital_patrol_warning,
};

// These complete script spans include source-only staging. Only the
// listed operations are omitted; dialogue, flags, waits and exits still go
// through the normal graph projection. The graph checks callback bodies.
pub fn callbackScene(raw: []const u8) ?CallbackScene {
    if (std.mem.startsWith(u8, raw, &.{ 0x0B, 2, 0x12, 0, 98, 0x1C, 0, 3, 6, 2, 0x0C }) and raw.len >= 0x5B and
        std.mem.eql(u8, &identity.sha256Hex(raw[0..0x5B]), "e330badd5bdf10bace13924cb41790cd81fb4e6d9c0e36a3d0e49fc0fe72b5e9")) return .milich_town_choice;
    if (std.mem.startsWith(u8, raw, &.{ 9, 0xC3, 0x80, 0x11, 0x80, 3, 0x0B, 7, 0x12, 0, 61 }) and raw.len >= 0x1D and
        std.mem.eql(u8, &identity.sha256Hex(raw[0..0x1D]), "f6bd3331ca7e280572be24f4bf285011a53246e95be31057bc7d1551942183fc")) return .milich_town_reply;
    if (std.mem.startsWith(u8, raw, &.{ 9, 0xC3, 0x40, 0x32 }) and raw.len >= 0x52 and
        std.mem.eql(u8, &identity.sha256Hex(raw[0..0x52]), "66598205e5a8a28c00b83ea6b35612b4267ed896590f04548f9dd7f75f6f0c50")) return .mina_departure;
    if (std.mem.startsWith(u8, raw, &.{ 0x0B, 2, 0x12, 0, 61, 0x1C, 0, 3 })) {
        if (raw.len >= 0x22C and std.mem.eql(u8, &identity.sha256Hex(raw[0..0x22C]), "4fa8f60c5682e438537ccb06770eab34002f5779c3ef0cf9aaba807b48c78b95")) return .mina_dance;
        if (raw.len >= 0x1C5 and std.mem.eql(u8, &identity.sha256Hex(raw[0..0x1C5]), "8878f95679685995b2f5b156c7b457bdaa4184cc13ce3cc9fb8107ad13829ddf")) return .mina_dance;
    }
    if (std.mem.startsWith(u8, raw, &.{ 9, 42, 64, 0x32, 0x80, 0, 20, 5, 0x32, 0, 0, 20, 5 }) and raw.len >= 0x5D and
        std.mem.eql(u8, &identity.sha256Hex(raw[0..0x5D]), "29e65181d3ece5d4d1099bee1e8124d0147578fdb68be7b8c0303d6461ab5f52")) return .gregminster_muster;
    if (std.mem.startsWith(u8, raw, &.{ 0x11, 0x80, 2, 0x0B, 2, 0x12, 0, 27, 0x1C, 0, 0, 2, 2 }) and raw.len >= 0x3A and
        std.mem.eql(u8, &identity.sha256Hex(raw[0..0x3A]), "9b44b1ef49cd1cf1d1c2fc1b319780cc3ed0cf59a366237a5d31649d059f859e")) return .gregminster_muster_reply;
    if (std.mem.startsWith(u8, raw, &.{ 0x11, 0x80, 0, 0, 0, 10, 10, 10, 1, 0x1C, 0, 0, 92 }) and raw.len >= 17 and
        std.mem.eql(u8, &identity.sha256Hex(raw[0..17]), "d5ebd16c7dab47be2e665aea9ad96c5ca0f80f814e04df72ef33be3d3f5f7888")) return .gregminster_closed_door;
    if (std.mem.startsWith(u8, raw, &.{ 9, 0xC3, 4, 0x10, 23, 16, 0x11, 0x80, 0 }) and raw.len >= 0x2DF and
        std.mem.eql(u8, &identity.sha256Hex(raw[0..0x2DF]), "3292990064a0d26787623c4272183b4663c58bf3ecf5f8eb5d21facce751e1e8")) return .kimberly_letter;
    if (std.mem.startsWith(u8, raw, &.{ 0x41, 0xF2, 0x2A, 0x3A, 9, 0x3A, 10 }) and raw.len >= 0x7D and
        std.mem.eql(u8, &identity.sha256Hex(raw[0..0x7D]), "3de1cd0c12f76a00c0c9d75a64c353e2e1319f290b086eec13725c73a000e251")) return .palace_war;
    if (std.mem.startsWith(u8, raw, &.{ 0x0A, 10, 0x48, 0x40, 0x41, 0xF2, 0x2A, 0x2B }) and raw.len >= 0x58 and
        std.mem.eql(u8, &identity.sha256Hex(raw[0..0x58]), "51468ddd1042f5d121804db491c32738e608f37f9d281069b217c32fd7bcec8c")) return .palace_war_prelude;
    const debrief = [_]struct { prefix: []const u8, len: usize, digest: []const u8 }{
        .{ .prefix = &.{ 0x32, 3, 2, 14, 5, 0x33, 0x0B, 3 }, .len = 0x4D, .digest = "2671eb837c99d1c89c5264c359374776f6f765aa9bc34f781f9557e894e2e048" },
        .{ .prefix = &.{ 0x0B, 4, 0x12, 0, 118, 0x1C, 0, 0, 8 }, .len = 0x5A, .digest = "f85c6aeb09ae240a163ce43c9df9f0a3f6fc558671411adcc0b8d59bdbd8608e" },
        .{ .prefix = &.{ 0x0B, 6, 0x12, 0, 122, 0x1C, 0, 0, 16 }, .len = 0x32, .digest = "1e0a3bee084cb684f004a74aa6cc7831c186375103852603cb9e5af3d16975bf" },
        .{ .prefix = &.{ 0x0A, 10, 0x0B, 2, 0x12, 0, 23 }, .len = 0x4A, .digest = "bf0d4c5af168a7748ec19d1b57881ed7da51a97f80fc8383c5da9762bc9dae15" },
        .{ .prefix = &.{ 0x0A, 10, 0x17, 9, 0x12, 1, 157 }, .len = 0x30, .digest = "61004354cff3a9aec364fdd799a1f1146d2389fd7bdce62c07062b47c61349c9" },
    };
    for (debrief) |span| {
        if (raw.len >= span.len and std.mem.startsWith(u8, raw, span.prefix) and
            std.mem.eql(u8, &identity.sha256Hex(raw[0..span.len]), span.digest)) return .palace_debrief;
    }
    if (std.mem.startsWith(u8, raw, &.{ 0x45, 0, 0x45, 1, 0x45, 2 }) and raw.len >= 0xDD and
        std.mem.eql(u8, &identity.sha256Hex(raw[0..0xDD]), "d15ea50e0a75c5da8251fa9662ba4e67a6fdd7b5b3a22acca9b3f94a1727cee9")) return .palace_recruit_debug;
    const kouan = [_]struct { prefix: []const u8, len: usize, digest: []const u8 }{
        .{ .prefix = &.{ 0x11, 0x80, 0, 0, 0, 10, 10, 10, 1 }, .len = 0x10, .digest = "0f97d7f733d2296cae81da8ae56a187b37d9bb50724db238bae2b071016ad638" },
        .{ .prefix = &.{ 0x17, 0, 0x1C, 1, 0, 127, 2, 0x18, 0x32, 0x80 }, .len = 0x0F, .digest = "79d9106cccb3ef116033dd2d13f37f5ea889f07fa6fd1dc3a1175c1bc825d887" },
        .{ .prefix = &.{ 0x10, 12, 53, 0x11, 0x80, 0, 0x11, 2, 2, 0x0B, 2, 0x12, 0, 44 }, .len = 0x45, .digest = "f9ea9df1ba05c6a32dcdbe4c745c4fcdf03068d532d569cee33e4abb364ff22e" },
        .{ .prefix = &.{ 0x10, 31, 45, 0x11, 0x80, 0, 0x11, 3, 2, 0x0B, 3, 0x12, 0, 15 }, .len = 0x7B, .digest = "26b56d3303fb047743ebce9a42714e4394a2b91ac02c44f759e3e9a303b55f63" },
        .{ .prefix = &.{ 0x11, 3, 3, 0x0B, 3, 0x12, 0, 15, 0x1C, 0, 0, 40, 2, 0x0C }, .len = 0x1B, .digest = "c690ce22ed2e95f624c28ff380ac6256b6f77d839ae72a834ccb0342f63678bb" },
        .{ .prefix = &.{ 0x11, 0x80, 1, 0x11, 3, 3, 0x0B, 3, 0x12, 0, 15, 0x1C, 0, 0 }, .len = 0x1D, .digest = "8facbdd6e9ca7d527c3627cd15ab6e63a38390962e6ea95bb3dd66c47970b019" },
        .{ .prefix = &.{ 8, 0, 20, 0x41, 0x59, 0x0B, 4, 0x12, 0, 30, 0x1C, 0, 0, 79 }, .len = 0x67, .digest = "cb144dd0b8d8fb78e511dcbe63436ac2109e359cb72f68286ad05f01e22c7c97" },
    };
    for (kouan) |span| {
        if (raw.len >= span.len and std.mem.startsWith(u8, raw, span.prefix) and
            std.mem.eql(u8, &identity.sha256Hex(raw[0..span.len]), span.digest)) return .kouan_exterior;
    }
    if (std.mem.startsWith(u8, raw, &.{ 8, 0, 10, 0x17, 6 }) and raw.len >= 0x4E and
        std.mem.eql(u8, &identity.sha256Hex(raw[0..0x4E]), "38ae37acdf33a92c708f14fff3a107d55d77a006259301a3c01b1fa7abdd5274")) return .kouan_guard_scene;
    if (std.mem.startsWith(u8, raw, &.{ 0x10, 21, 15, 0x11, 0x80, 3, 0x11, 8, 1 })) {
        if (raw.len >= 0x58 and std.mem.eql(u8, &identity.sha256Hex(raw[0..0x58]), "004ce813dc5157cc1d3661d3d6544fb33038edf5f33657c19f53bd89528c2036")) return .kouan_rescue;
        if (raw.len >= 0x4B and std.mem.eql(u8, &identity.sha256Hex(raw[0..0x4B]), "09eae0ec494c23b3c081a4e8a06ee02aa649af85ee4ca777972d0c6d16f26823")) return .kouan_rescue;
    }
    if (std.mem.startsWith(u8, raw, &.{ 0x0A, 40, 8, 2, 100, 0x0A, 20 }) and raw.len >= 0x4C and
        std.mem.eql(u8, &identity.sha256Hex(raw[0..0x4C]), "18c61ac40fd14cacf07c5dc595d7f80c914cf53236422d82779ed38212582d98")) return .final_court_council;
    if (std.mem.startsWith(u8, raw, &.{ 0x4D, 3, 6, 1, 0x4D, 2, 6 }) and raw.len >= 0x93 and raw[0x92] == 0xFD and
        std.mem.eql(u8, &identity.sha256Hex(raw[0..0x92]), "e3cf92f5eb5880ad96bc9aa929eeea4581f105d379c7197613979605296110bd")) return .final_court_departure;
    if (std.mem.startsWith(u8, raw, &.{ 0x41, 25, 0x0A, 25, 0x0A, 15, 0x4D, 0, 5 }) and raw.len >= 0xB7) {
        const digest = identity.sha256Hex(raw[0..0xB7]);
        if (std.mem.eql(u8, &digest, "3240b31ca254876b73e4beba1062b5c2b8ec27e5710b01af0c37bfc6e6849983") or
            std.mem.eql(u8, &digest, "017092ac042f266c221685aef3575cb2c8359dcaa141b355d646e79d603d5020")) return .late_toran_departure;
    }
    if (std.mem.startsWith(u8, raw, &.{ 0x41, 0x69, 9, 0xCD, 4 }) and raw.len >= 0x95 and
        std.mem.eql(u8, &identity.sha256Hex(raw[0..0x95]), "3bd3212826efd4c6dff867e4cebff4e6efc553020e28e5758be8d6c7e97a3b4b")) return .village_departure;
    if (std.mem.startsWith(u8, raw, &.{ 9, 0xCD, 0x10, 0x42, 0x11 }) and raw.len >= 0x129 and
        std.mem.eql(u8, &identity.sha256Hex(raw[0..0x129]), "5bae888c89d1b29c61bd5751414e5df9e2296e91ee7e94b53061bcb9cac9b760")) return .village_return;
    if (std.mem.startsWith(u8, raw, &.{ 9, 0xD6, 4, 0x10, 19, 45 }) and raw.len >= 0x13E and
        std.mem.eql(u8, &identity.sha256Hex(raw[0..0x13E]), "6ab6ac6367181bdf8dbe4f50e663f903d4bd2e6b92bcbf5d342cf56959f40c43")) return .castle_staging;
    if (std.mem.startsWith(u8, raw, &.{ 0x41, 0x56, 9, 0xD6, 8 }) and raw.len >= 0x1CE and
        std.mem.eql(u8, &identity.sha256Hex(raw[0..0x1CE]), "1687948aeba5ee2221ee06ffbf65481c522e3b14a287de7c701f7379417f6bdc")) return .castle_battle;
    if (std.mem.startsWith(u8, raw, &.{ 0x41, 0x4C, 9, 0xD6, 0x20 }) and raw.len >= 0xB5 and
        std.mem.eql(u8, &identity.sha256Hex(raw[0..0xB5]), "f22e892edf801aa4d75ac57a3f5c50f0d8d09b4cf6f6d12620aaed6d5619aaf2")) return .castle_aftermath;
    if (std.mem.startsWith(u8, raw, &.{ 0x41, 0x59, 9, 0xD5, 1 }) and raw.len >= 0x233 and
        std.mem.eql(u8, &identity.sha256Hex(raw[0..0x233]), "1da7b5a02e0638bbf5bf491cc6412bb168a2648cd1ce3a59ae96aebf0a56c061")) return .late_village_arrival;
    if (std.mem.startsWith(u8, raw, &.{ 9, 0xD5, 2, 0x10, 23, 45 }) and raw.len >= 0x142 and
        std.mem.eql(u8, &identity.sha256Hex(raw[0..0x142]), "3c30115cec9f63ea9f2049cd39def05d926cf758583f293ba285a47731e8ad9f")) return .late_village_choice;
    if (std.mem.startsWith(u8, raw, &.{ 0x41, 0x96, 0, 0, 10, 11, 12, 1 }) and raw.len >= 0x17 and
        std.mem.eql(u8, &identity.sha256Hex(raw[0..0x17]), "658b5642912c0aee77be296a6b6d5088db545f2479a5f913e061bc5480855b7f")) return .late_village_reply;
    if (std.mem.startsWith(u8, raw, &.{ 9, 0xD2, 1, 9, 0xD2, 2, 0x3D }) and raw.len >= 0x51 and
        std.mem.eql(u8, &identity.sha256Hex(raw[0..0x51]), "b240f32a76678410431e4bfe76f14700f32165555a9b3c726a9af6882267dd49")) return .tigerwolf_terrace;
    for ([_]u8{ 0, 1 }, [_]u8{ 31, 23 }, [_]u8{ 6, 46 }) |facing, x, y| {
        if (std.mem.startsWith(u8, raw, &.{ 9, 0xD2, 1, 0x3D, 0x0B, 1, 0x80, facing, 0x30, 7, 0x80, 1, x, 7, 0x80, 2, y, 7, facing, 1, 0xFE, 7, facing, 2, 0xFE, 0x31, 0xFD })) return .tigerwolf_entry;
    }
    if (std.mem.startsWith(u8, raw, &.{ 9, 0xD2, 4, 0x10, 32, 23 }) and raw.len >= 0xD4 and
        std.mem.eql(u8, &identity.sha256Hex(raw[0..0xD4]), "b99086b7e4f7dceb3a5248229c14b2681b2d3b8799517579767c985131a6b81d")) return .tigerwolf_meeting;
    if (std.mem.startsWith(u8, raw, &.{ 9, 0xD2, 8, 0x42, 0x13 }) and raw.len >= 0xED and
        std.mem.eql(u8, &identity.sha256Hex(raw[0..0xED]), "6179e2f220ead4eeca0b2f15fc5e20d29a1140eef6cf89b2539a905963612f8c")) return .tigerwolf_flight;
    if (std.mem.startsWith(u8, raw, &.{ 0x29, 0xD2, 1, 0x3D, 0x0C, 0x80, 0, 0x3D, 0x0B, 0, 0x80, 0, 3, 0, 23, 52, 0xFD }) or
        std.mem.startsWith(u8, raw, &.{ 0x29, 0xD2, 1, 0x3D, 0x0C, 0x80, 2, 0x3D, 0x0B, 0, 0x80, 0, 3, 1, 0xFE, 0xFE, 0xFD })) return .tigerwolf_door;
    if (std.mem.startsWith(u8, raw, &.{ 0x0B, 0x80, 0x12, 0, 19, 0x1C, 0, 0 }) and raw.len >= 18 and
        (raw[8] == 24 or raw[8] == 26) and
        std.mem.eql(u8, raw[9..18], &.{ 2, 0x0C, 0x32, 0x80, 0, 1, 5, 0x33, 0xFD })) return .tigerwolf_warning;
    if (std.mem.startsWith(u8, raw, &.{ 0x30, 7, 0x80, 1, 0xFF, 7, 0x80, 2, 0xFF, 0x31, 0x3B, 3, 8, 21 }) and raw.len >= 0x1A3 and
        std.mem.eql(u8, &identity.sha256Hex(raw[0..0x1A3]), "0507dc5e73f12e950718cd1822fdb6d99ccb14c414600216b01a412cd3b53f63")) return .seek_rescue;
    if (std.mem.startsWith(u8, raw, &.{ 0x41, 0x68, 9, 0xCF, 0x10 }) and raw.len >= 0x15B and
        std.mem.eql(u8, &identity.sha256Hex(raw[0..0x15B]), "bd9df5914796bc23157766c4ff921b3447ae0c13334ba8259b38b48c26ba5b09")) return .seek_farewell;
    if (std.mem.startsWith(u8, raw, &.{ 0x30, 0x0F }) and raw.len >= 0x78 and raw[3] == 0x40) {
        const digest = identity.sha256Hex(raw[0..0x78]);
        for ([_][]const u8{
            "42dc5c487c39c042f5dfcc626952760033bf4c0109055afa6ebc959e8566bcc2",
            "5861768095784d32bbb601fc3d648f0e090ad47ae16aa5a142ace85c3a941465",
            "9f6bcc2bb1f0637d2e860f4849de4f8b83aee50fb907d7c075ec176485547c6d",
        }) |expected| if (std.mem.eql(u8, &digest, expected)) return .seek_scenery;
    }
    if (std.mem.startsWith(u8, raw, &.{ 9, 0xCE, 2, 0x10, 39, 45 }) and raw.len >= 0x12F and
        std.mem.eql(u8, &identity.sha256Hex(raw[0..0x12F]), "34741de790e31201353139bb899b1072c683fcf5a1935caf89fe735bab390302")) return .castle_rescue_battle;
    if (std.mem.startsWith(u8, raw, &.{ 9, 0xCE, 0x10, 0x3B, 4 }) and raw.len >= 0x1D2 and
        std.mem.eql(u8, &identity.sha256Hex(raw[0..0x1D2]), "1fa0865f68e9f0a5eb2053f0fa44c9df3e6ba5169b2054d0fa1acd9531e65c36")) return .castle_rescue_reply;
    if (std.mem.startsWith(u8, raw, &.{ 0x0B, 9, 0x12, 0, 107, 0x1C, 0, 2 }) and raw.len >= 0x47 and
        std.mem.eql(u8, &identity.sha256Hex(raw[0..0x47]), "a6bb56425933cba0d905a6803669d7bb874677db66d20f561b21a98116976681")) return .castle_rescue_recruit;
    if (std.mem.startsWith(u8, raw, &.{ 0x41, 0x28, 0x10, 38, 38, 0x11, 0x80, 2 }) and raw.len >= 0x24 and
        std.mem.eql(u8, &identity.sha256Hex(raw[0..0x24]), "06c0cd9719cd7b5b22be736490f261823930729deb41ee98bc3dda2aa308a60d")) return .castle_rescue_exit_warning;
    if (std.mem.startsWith(u8, raw, &.{ 9, 0xC2, 1, 0x10, 27, 18 }) and raw.len >= 0x23C and
        std.mem.eql(u8, &identity.sha256Hex(raw[0..0x23C]), "c0269fad864288cc92c857d48922c4a13255227ece77d867b00d6ddd4b4dc5ed")) return .hermitage_abduction;
    if (std.mem.startsWith(u8, raw, &.{ 0x17, 0x80, 0x12, 1, 8, 0x1C, 1, 1, 3 }) and raw.len >= 0x1E and
        std.mem.eql(u8, &identity.sha256Hex(raw[0..0x1E]), "9c64b2a63af8a028feafdb28187112614f11357887abb903002f035b525ba38c")) return .hermitage_boat;
    if (std.mem.startsWith(u8, raw, &.{ 9, 0xC7, 4, 0x0B, 0, 0x12, 0, 40 }) and raw.len >= 0x54 and
        std.mem.eql(u8, &identity.sha256Hex(raw[0..0x54]), "d26cc72d3d25e4134ed7a53097167676c8213e6e944741962bdacaf41696169e")) return .moravia_kessler;
    if (std.mem.startsWith(u8, raw, &.{ 9, 0xC7, 8, 0x0B, 1, 0x12, 0, 78 }) and raw.len >= 0x50 and
        std.mem.eql(u8, &identity.sha256Hex(raw[0..0x50]), "51f786775fb74a0eeabb1b7c53d65dc74ec3989b8443922fc28a95d5895fb051")) return .moravia_ledon;
    if (std.mem.startsWith(u8, raw, &.{ 9, 0xC7, 2, 0x10, 32, 36 }) and raw.len >= 0x156 and
        std.mem.eql(u8, &identity.sha256Hex(raw[0..0x156]), "03c38cf99d4011e81c2252b924d400de58bcbe4bf31cb08be529fffd322e4e2a")) return .moravia_gate;
    if (std.mem.startsWith(u8, raw, &.{ 9, 0xD3, 1, 7, 0x80, 1, 0xFE }) and raw.len >= 0x88 and
        std.mem.eql(u8, &identity.sha256Hex(raw[0..0x88]), "06fa143f40e1ebc57761639d21d248aec1f9ce095f2082102f19165fe71a6c9b")) return .siege_arrival;
    if (std.mem.startsWith(u8, raw, &.{ 9, 0xD3, 2, 0x11, 0x80, 0 }) and raw.len >= 0x33 and
        std.mem.eql(u8, &identity.sha256Hex(raw[0..0x33]), "c010306dddc313801ed565be0883eb79d541a99ca72becbd1a63ba375db7a237")) return .siege_greeting;
    if (std.mem.startsWith(u8, raw, &.{ 9, 0xD3, 4, 0x32, 3, 4 }) and raw.len >= 0x1A and
        std.mem.eql(u8, &identity.sha256Hex(raw[0..0x1A]), "a3258e440696392a9417ee03cecd1016e6d97b0b340816136e6e8cfae93903d2")) return .siege_actor_move;
    if (std.mem.startsWith(u8, raw, &.{ 9, 0xD3, 8, 0x10, 22, 55 }) and raw.len >= 0xBA and
        std.mem.eql(u8, &identity.sha256Hex(raw[0..0xBA]), "e99e33f031de2998f298114b18568d3f71afc3f1553d1929e0089d78d0cafa84")) return .siege_choice;
    if (std.mem.startsWith(u8, raw, &.{ 9, 0xD3, 0x10, 0x10, 46, 32 }) and raw.len >= 0x83 and
        std.mem.eql(u8, &identity.sha256Hex(raw[0..0x83]), "d247f48ab7cebc371da3202fd329d4e1aac17280267d09ecfd727d253207146b")) return .siege_briefing;
    if (std.mem.startsWith(u8, raw, &.{ 9, 0xD3, 0x40, 0x32, 5, 3 }) and raw.len >= 0x1C2 and
        std.mem.eql(u8, &identity.sha256Hex(raw[0..0x1C2]), "3be8bc12b28216afb65a550f9a9e683646acecf5d89e32890f0993c181f88b32")) return .siege_departure;
    if (std.mem.startsWith(u8, raw, &.{ 0, 0, 10, 10, 12, 1, 0x1C, 0, 0, 0x4D, 2, 1, 0, 0x46, 0xFD })) return .siege_blocked_exit;
    if (std.mem.startsWith(u8, raw, &.{ 9, 0xC4, 4, 0x10, 9, 61 }) and raw.len >= 0x48E and
        std.mem.eql(u8, &identity.sha256Hex(raw[0..0x48E]), "ef6d38936e2f2041d38403fb6c2b4d3a955f9c2cfeab605277bb21083a3bc3bd")) return .soniere_escape;
    if (std.mem.startsWith(u8, raw, &.{ 9, 0xC4, 8, 0x10, 13, 58, 0x11, 0x80, 1, 0x40, 0xFE, 1, 14, 56, 0x0F, 0, 0x0A, 10, 0x41, 0xA6, 0x40, 0xFE, 3, 4, 48, 0x0F, 2, 0x10, 9, 57, 0xFD })) return .soniere_open;
    if (std.mem.startsWith(u8, raw, &.{ 0x29, 0xC4, 8, 0x10, 10, 58, 0x10, 13, 58, 0x11, 0x80, 1, 0x40, 0xFE, 0, 14, 56, 0x0F, 1, 0x0A, 10, 0x41, 0xA6, 0x40, 0xFE, 2, 4, 48, 0x0F, 3, 0x0A, 5, 0xFD })) return .soniere_close;
    if (std.mem.startsWith(u8, raw, &.{ 0x41, 0x32, 3, 0, 39, 19, 0xFD })) return .soniere_door;
    if (std.mem.startsWith(u8, raw, &.{ 9, 0xC6, 4, 0x11, 0, 1 }) and raw.len >= 0x63 and
        std.mem.eql(u8, &identity.sha256Hex(raw[0..0x63]), "baa956700ca80eff77fbe69261c316d473e8373296067e556f3a4c714db40820")) return .scouting_battle;
    if (std.mem.startsWith(u8, raw, &.{ 9, 0xC6, 8, 0x0B, 0, 0x12, 0, 35 }) and raw.len >= 0x2B6 and
        std.mem.eql(u8, &identity.sha256Hex(raw[0..0x2B6]), "4f7cc99f52051b01b4917be79e5c0bc1ea1c1255f29c1812fa4f0632167a825c")) return .scouting_party;
    if (std.mem.startsWith(u8, raw, &.{ 9, 0xC6, 0x10, 0x0B, 3 }) and raw.len >= 0x2B and
        std.mem.eql(u8, &identity.sha256Hex(raw[0..0x2B]), "fd8fecb01f961782b38d02656fd5400980f06332358ea695ab268425a70aa284")) return .scouting_order;
    if (std.mem.startsWith(u8, raw, &.{ 0x41, 0x19, 0x29, 0xC6, 0x10 }) and raw.len >= 0x11 and
        std.mem.eql(u8, &identity.sha256Hex(raw[0..0x11]), "22a4717c77630054edec6e226e65c5a71efddd87f8c8cf2508aff8c22f1e7469")) return .scouting_reply;
    if (std.mem.startsWith(u8, raw, &.{ 0x32, 6, 2, 3, 1, 0, 5 }) and raw.len >= 0x2E and
        std.mem.eql(u8, &identity.sha256Hex(raw[0..0x2E]), "f9d12c442ac6b3d2848f60ffcfea4087f6bf242d89f5495d367b7ce44c89c453")) return .scouting_block;
    if (std.mem.startsWith(u8, raw, &.{ 0x0B, 8, 0x12, 0, 91 }) and raw.len >= 0x2D and
        std.mem.eql(u8, &identity.sha256Hex(raw[0..0x2D]), "a5550b8313e66cc06344d4ef6cf26bdb73d223fad2ca73f217996445102a31ae")) return .scouting_recruit;
    if (std.mem.startsWith(u8, raw, &.{ 0x0B, 9, 0x12, 0, 68 }) and raw.len >= 0x59 and
        std.mem.eql(u8, &identity.sha256Hex(raw[0..0x59]), "85aae34ddcd10e9f6099d937aa6c96cff2735dac7aba708f71cc00e2b680b608")) return .scouting_growth;
    if (std.mem.startsWith(u8, raw, &.{ 9, 0xD1, 2, 0x10, 30, 43, 0x10, 26, 43 }) and raw.len >= 0x3E6 and
        std.mem.eql(u8, &identity.sha256Hex(raw[0..0x3E6]), "496ec206edee5d1bb573adabe4da269b60e8f1fc14f06a8a8e7adb6fc274b96a")) return .dragon_grass;
    if (std.mem.startsWith(u8, raw, &.{ 9, 0xD0, 2, 0x10 }) and raw.len >= 0x1AB) {
        const digest = identity.sha256Hex(raw[0..0x1AB]);
        if (std.mem.eql(u8, &digest, "4c00de2b131c1d972c396a81abf97c5eb1d4b1258da76f0e715af746d98692cb") or
            std.mem.eql(u8, &digest, "2606a5edd7529104306b6c7e437b5aa938ed43a765ff7962abf28d486dbe175a")) return .fortress_search;
    }
    if (raw.len >= 0x5E and raw[0] == 0x11 and raw[3] == 0x10 and raw[9] == 0x3D) {
        const digest = identity.sha256Hex(raw[0..0x5E]);
        if (std.mem.eql(u8, &digest, "c6cbeaae93f8fa70310f94b21fbffb50d5c1fab880063e4c23037b4671faf9c8") or
            std.mem.eql(u8, &digest, "1a3e1c124e3cc5dfbadfac081a371c2da076d39b864cf86011d659cb9c9ce38d")) return .fortress_search_reply;
    }
    if (std.mem.startsWith(u8, raw, &.{ 9, 0xD0, 0x10, 0x50, 1, 0x59 }) and raw.len >= 0x7D and
        std.mem.eql(u8, &identity.sha256Hex(raw[0..0x7D]), "17181acc91137fa1fd8cc4b34ce38d4725552ee99f5def3465ebe0489399e8af")) return .fortress_flight;
    if (std.mem.startsWith(u8, raw, &.{ 0x41, 0x53, 9, 0xD0, 0x20, 0x20, 29 }) and raw.len >= 0xDF and
        std.mem.eql(u8, &identity.sha256Hex(raw[0..0xDF]), "77e21d6b9938eced4fa3fe8cb4ca720b3fb3d1af1f4cb391f4fdb7b7ff19ebfe")) return .fortress_leave;
    if (std.mem.startsWith(u8, raw, &.{ 0x41, 0x4A, 9, 0xD0, 0x80, 9, 22, 8 }) and raw.len >= 0x1EB and
        std.mem.eql(u8, &identity.sha256Hex(raw[0..0x1EB]), "578e7a67432ed3671a0ef80a88e816b2d692920fe10998e653f4b1062efe8780")) return .fortress_recruit;
    if (std.mem.startsWith(u8, raw, &.{ 9, 0xC5, 1, 0x10 })) {
        if (raw.len >= 0x388 and std.mem.eql(u8, &identity.sha256Hex(raw[0..0x388]), "1fa6074b8d0271ebc1e4b03f4cae143e84063d07982a8a45dc690de1fef60639")) return .qlon_release;
        if (raw.len >= 0x387 and std.mem.eql(u8, &identity.sha256Hex(raw[0..0x387]), "6730299fcd782ce38312bbd42ae83e9c79c2a851ad14e9e57d7ee417676b5660")) return .qlon_release;
    }
    if (std.mem.startsWith(u8, raw, &.{ 9, 0xC5, 4, 0x45, 0xFF, 75 }) and raw.len >= 0x9E and
        std.mem.eql(u8, &identity.sha256Hex(raw[0..0x9E]), "35ad6416fbece3749648ceee6dfb3d38db2a43ede0b654d5efeecf8b2764e15f")) return .qlon_orders;
    if (std.mem.startsWith(u8, raw, &.{ 0x41, 0x19, 9, 0xC5, 8 }) and raw.len >= 0x32 and
        std.mem.eql(u8, &identity.sha256Hex(raw[0..0x32]), "9eb29222eb75fc8cdca07f8a893689f0ea5a0254d6c59bb744836e5852175098")) return .qlon_reply;
    if (std.mem.startsWith(u8, raw, &.{ 0x10, 39, 75 })) {
        if (raw.len >= 0x29 and std.mem.eql(u8, &identity.sha256Hex(raw[0..0x29]), "4a9f9eded19357437d612893b492bbfd90016d2c5ad3fd1eb0e08d1aaf771919")) return .qlon_exit;
        if (raw.len >= 0x17 and std.mem.eql(u8, &identity.sha256Hex(raw[0..0x17]), "d86f54e2d4641e6ce881c034c3de3ae6416bf687a72acdc48938cd00d2d86ec0")) return .qlon_exit;
    }
    if (std.mem.startsWith(u8, raw, &.{ 9, 0xCA, 1, 0x10 }) and raw.len >= 0x224 and
        std.mem.eql(u8, &identity.sha256Hex(raw[0..0x224]), "9b0af482f7d53e3e906dbdf1af95d21af90997e53b54c1ba74c73d29178c6b96")) return .lorimar_gate;
    if (std.mem.startsWith(u8, raw, &.{ 9, 0xCA, 2, 0x10 }) and raw.len >= 0xF7 and
        std.mem.eql(u8, &identity.sha256Hex(raw[0..0xF7]), "cecf3d1987ad90c49a0fb1dd39e0bf9b1e11a037953d42b42c8c73d77d86e0ea")) return .lorimar_reply;
    if (std.mem.startsWith(u8, raw, &.{ 0x10, 35, 55, 0x11, 0x80, 3 }) and raw.len >= 0x8A and
        std.mem.eql(u8, &identity.sha256Hex(raw[0..0x8A]), "2586e5a442880b04ada6cef7e9b04aa4ddfd93f682527d4c037072b5dab7e4cf")) return .lorimar_recruit;
    if ((std.mem.startsWith(u8, raw, &.{ 9, 0xCA, 8 }) and raw.len >= 0x1F and
        std.mem.eql(u8, &identity.sha256Hex(raw[0..0x1F]), "a5f756b12e79a9e165560cf72d37d85a6f2216bc3b0a432a2937a033c823d9f8")) or
        (std.mem.startsWith(u8, raw, &.{ 0x41, 0x19, 9, 0xCA, 0x10 }) and raw.len >= 0x2A and
            std.mem.eql(u8, &identity.sha256Hex(raw[0..0x2A]), "d307adef367574f05134e932d5f8f0e7ded5964be79c2da923ed201e7ad3087a")) or
        (std.mem.startsWith(u8, raw, &.{ 9, 0xCA, 4, 0x0B, 5 }) and raw.len >= 0x52 and
            std.mem.eql(u8, &identity.sha256Hex(raw[0..0x52]), "aaee6208f5395ff83552267f3458a3febef58ff55901f8fe439944fb890dec9a"))) return .lorimar_followup;
    if (std.mem.startsWith(u8, raw, &.{ 9, 0xCE, 1, 0x42, 22 }) and raw.len >= 0x4B2 and
        std.mem.eql(u8, &identity.sha256Hex(raw[0..0x4B2]), "fc0a1ed03aec9a7f04758f2677bd06249eafdc48edd56c222b283bbbb23a6db3")) return .warriors_hix;
    if (std.mem.startsWith(u8, raw, &.{ 0x41, 0x53, 9, 0xCE, 4 }) and raw.len >= 0x218 and
        std.mem.eql(u8, &identity.sha256Hex(raw[0..0x218]), "37986f2b5b77cf0bc8e238ee447acb80e6eb97a635b5516ae61e93925187414e")) return .warriors_tengaar;
    if (std.mem.startsWith(u8, raw, &.{ 9, 0xCE, 0x20, 0x0B, 11 }) and raw.len >= 0x18 and
        std.mem.eql(u8, &identity.sha256Hex(raw[0..0x18]), "952620fa9c28e5f3529900436dfab3796b88dfacd6a63c20384a3c097ce678d8")) return .warriors_reply;
    if (std.mem.startsWith(u8, raw, &.{ 0x29, 0xCE, 0x20, 9, 0xDD, 0x80, 0x41, 0x18, 0x42, 0x14, 3, 0xFC, 2, 1, 31, 58, 0xFD })) return .warriors_return;
    if (std.mem.startsWith(u8, raw, &.{ 9, 0xCB, 1, 0x10, 42, 64 }) and raw.len >= 0x1BD and
        std.mem.eql(u8, &identity.sha256Hex(raw[0..0x1BD]), "7d1e1adfc9a147bac50b7d8e299d09b618de966e80bd81d64787f1842a54cabf")) return .kirov_arrival;
    if (std.mem.startsWith(u8, raw, &.{ 0x41, 0x4E, 9, 0xCB, 0x40 }) and raw.len >= 0x194 and
        std.mem.eql(u8, &identity.sha256Hex(raw[0..0x194]), "2f184e2bd6664f0ef141431fbd28d5b7d2c39d02532f58e7403d3f93227f7edb")) return .kirov_battle;
    if (std.mem.startsWith(u8, raw, &.{ 9, 0xCC, 4, 8, 0, 10 }) and raw.len >= 0x115 and
        std.mem.eql(u8, &identity.sha256Hex(raw[0..0x115]), "f22ca005429755d498a5895e8ce9d0bed75c769d6a810bc4a9cf9b40db64f26e")) return .kirov_departure;
    if (std.mem.startsWith(u8, raw, &.{ 9, 0xCC, 1, 0x10, 42, 63 }) and raw.len >= 0x192 and
        std.mem.eql(u8, &identity.sha256Hex(raw[0..0x192]), "ba2c6136eedfa2fb38778bad83a1dae18f35128cbdfba78fec38510c14e8a5ea")) return .kirov_meeting;
    if (std.mem.startsWith(u8, raw, &.{ 0x0B, 39, 0x12, 0, 103 }) and raw.len >= 0x31 and
        std.mem.eql(u8, &identity.sha256Hex(raw[0..0x31]), "f96e2a110d97629b3dbfee8f4ec264451136ec48ffccf7927ecb4ce5e693539b")) return .kirov_recruit;
    if (std.mem.startsWith(u8, raw, &.{ 0x0B, 39, 0x12, 0, 103 }) and raw.len >= 0x15 and
        std.mem.eql(u8, &identity.sha256Hex(raw[0..0x15]), "eb09a634a49458a1981bd767a3af5e64f9d2ef988389e112724777a902d004d7")) return .kirov_cups;
    if (std.mem.startsWith(u8, raw, &.{ 0x11, 0x80, 0, 0x0E, 0x0A, 5, 3 })) {
        for ([_][4]u8{ .{ 1, 17, 50, 0xFD }, .{ 2, 23, 35, 0xFD }, .{ 3, 17, 34, 0xFD }, .{ 5, 23, 34, 0xFD } }) |exit|
            if (std.mem.startsWith(u8, raw[7..], &exit)) return .kirov_exit;
    }
    for ([_]struct { prefix: []const u8, len: usize, digest: []const u8, scene: CallbackScene }{
        .{ .prefix = &.{ 0x32, 1, 2, 2, 0, 0, 5, 0x33 }, .len = 0x325, .digest = "1c279ea993616684a279fc27450f08d2ed8dc3f2dd343fd5449cb7c200769de3", .scene = .manor_rune },
        .{ .prefix = &.{ 0x41, 0x53, 7, 3, 1, 23 }, .len = 0xA8, .digest = "e3bd631e3ad89e37b2f586d3fd0696cd26e7329a719d09d09637bc20dbe19c8f", .scene = .manor_intro },
        .{ .prefix = &.{ 6, 1, 4, 1, 6, 0x0B, 4 }, .len = 0x57, .digest = "6934c1481047954f170255e5da160446fbf61fe64e153876c9c43c5bc4d2afde", .scene = .manor_ted_join },
        .{ .prefix = &.{ 9, 1, 0x20, 0x0B, 1, 0x12, 0, 6 }, .len = 0x9B, .digest = "4b57edb4be08db1fd1be6c413f611bafaf8fc6597baa161904372eb0656c114f", .scene = .manor_party_join },
        .{ .prefix = &.{ 0x41, 0x50, 0x10, 23, 36, 0x11, 0x80, 2 }, .len = 0x180, .digest = "e25fd7decbfdcb110855f36bba058d57453c6ae66702d8b41bfddef674e2e940", .scene = .manor_ted_choice },
        .{ .prefix = &.{ 0x10, 23, 40, 0x30, 7, 0, 1 }, .len = 0x60, .digest = "74f599f71fe104f1f32d1fef5ff2c2e5e4f5149310ae33c30b3072656a8075c0", .scene = .manor_leave },
        .{ .prefix = &.{ 0x0A, 10, 0x17, 4, 0x12, 1, 108 }, .len = 0xC5, .digest = "b62acc00e7d67fa633855467f299b3645e058306a847271db997449321354a04", .scene = .manor_reposition },
        .{ .prefix = &.{ 0x10, 23, 36, 0x0A, 10, 0x17, 5 }, .len = 0x1F4, .digest = "b05735af4fe7eba6c6dce30b381dfd9c387e4d639decc1629fec600abdffc6bb", .scene = .manor_departure },
        .{ .prefix = &.{ 0x17, 0, 0x12, 1, 2, 4, 1, 0 }, .len = 0x5E, .digest = "dc9da7e34bafb33c6d77dbe2b5a2a008aaabd3df35635b5daf74436ac3fa4ace", .scene = .manor_reply },
        .{ .prefix = &.{ 0x0B, 1, 0x12, 0, 6, 0x1C, 0, 0, 11 }, .len = 0x40, .digest = "e8edb7e2db341ffe3c9ea02f7638c2d85580e988c525c6e9a1a0700a777774fc", .scene = .manor_reply },
        .{ .prefix = &.{ 6, 2, 2, 2, 6, 0x80, 0, 6 }, .len = 0x1B, .digest = "a83e35ae32d978778cff18f3313606281344d20213d04073fbd7e94356bd8f6f", .scene = .manor_reply },
    }) |witness| {
        if (std.mem.startsWith(u8, raw, witness.prefix) and raw.len >= witness.len and
            std.mem.eql(u8, &identity.sha256Hex(raw[0..witness.len]), witness.digest)) return witness.scene;
    }
    if (std.mem.startsWith(u8, raw, &.{ 0x41, 0x2C, 3, 0, 131, 46, 0xFD }) or
        std.mem.startsWith(u8, raw, &.{ 0x41, 0x75, 3, 2, 19, 33, 0xFD }) or
        std.mem.startsWith(u8, raw, &.{ 0x41, 0x75, 3, 2, 27, 33, 0xFD })) return .manor_leave;
    if (std.mem.startsWith(u8, raw, &.{ 0x10, 42, 44, 0x11, 0x80, 3, 0x3B, 3, 8, 15, 23 }) and raw.len >= 0x6F and
        std.mem.eql(u8, &identity.sha256Hex(raw[0..0x6F]), "541b89a570745ba20933b72d531e6f9d835955915e8959f62993425c4bded414")) return .gallery_rehearsal;
    if (std.mem.startsWith(u8, raw, &.{ 0x10, 22, 21, 0x11, 0x80, 2, 0x3B, 5, 8, 2, 1, 35, 109 }) and raw.len >= 0x8A and
        std.mem.eql(u8, &identity.sha256Hex(raw[0..0x8A]), "f079c460390f9e088e8fc65cbb6b25e789725d4ebcfc35df977cf349b2f3f285")) return .entrance_party;
    if (std.mem.startsWith(u8, raw, &.{ 0, 0, 10, 10, 10, 1, 4, 0, 9, 2, 1, 0, 0xFD })) return .entrance_warning;
    if (std.mem.startsWith(u8, raw, &.{ 0x0B, 0x80, 4, 0, 3, 2, 0x0C, 0x46, 0x0A, 5 }) and raw.len >= 0x39 and
        std.mem.eql(u8, &identity.sha256Hex(raw[0..0x39]), "d4f1697510bf0a0a5b78fec3f07f6e08e0910b4c6d635cba3f6776d1d0224edf")) return .entrance_reply;
    if (std.mem.startsWith(u8, raw, &.{ 0x0A, 10, 0x32, 0, 4, 1, 0, 7, 1, 3, 5, 0x33 }) and raw.len >= 0x127 and
        std.mem.eql(u8, &identity.sha256Hex(raw[0..0x127]), "f54f1c9acc74aa96a04ec556abc29a9a78f710afb6ecc582f0410f0f72f511df")) return .castle_founding;
    if (std.mem.startsWith(u8, raw, &.{ 0x41, 25, 0x0A, 25, 0x0B, 0, 0x12, 0, 12 }) and raw.len >= 0x31) {
        const digest = identity.sha256Hex(raw[0..0x31]);
        if (std.mem.eql(u8, &digest, "5a7701e44ff919ed380bf11c13b9ac737a7d921a240b91415556c26f9638e90d")) return .dock_transfer;
        if (std.mem.eql(u8, &digest, "6c5d8bf3f236299eba766499cd3d3e8d1bd83edd6f91ce568e5084762bad4883")) return .dock_transfer_mode;
    }
    if (std.mem.startsWith(u8, raw, &.{ 0x41, 25, 0x0A, 25, 0x32, 1, 0, 23 }) and raw.len >= 0x78) {
        const digest = identity.sha256Hex(raw[0..0x78]);
        if (std.mem.eql(u8, &digest, "a4c05a50b36048c1dad5d0a9afbdc8788a4df06fda40553bda27cba14edd2d83") or
            std.mem.eql(u8, &digest, "eba5e09dc1ce4d9fc3e5e211e0d02bfae017c2daa5118833980c141cf58cea1d")) return .castle_council_transfer;
    }
    if (std.mem.startsWith(u8, raw, &.{ 0x17, 0, 0x12, 1, 46, 0x1C, 1, 4, 0 }) and raw.len >= 0x28 and
        std.mem.eql(u8, &identity.sha256Hex(raw[0..0x28]), "23ec67744501843a036a0f9763ab1fa0b00a16493f0bb3b4350ca69d93349b91")) return .inn_early_reply;
    if (std.mem.startsWith(u8, raw, &.{ 0x11, 1, 3, 0x17, 1, 0x12, 1, 2, 0x1C, 1, 4, 4, 2, 0x18, 9, 6, 1, 0xFD })) return .inn_hall_reply;
    if (std.mem.startsWith(u8, raw, &.{ 0x10, 47, 82, 0x3B, 4, 8, 2, 1, 35 }) and raw.len >= 0x70 and
        std.mem.eql(u8, &identity.sha256Hex(raw[0..0x70]), "7acf9be54703a350a32bba28dc6c2ac547a2f8cdbde650349557531ce87bec2b")) return .bandit_intro;
    if (raw.len >= 13 and std.mem.startsWith(u8, raw, &.{ 0x11, 0x80, 0, 0x0E, 0x0A, 2, 0x41 }) and
        (raw[7] == 6 or raw[7] == 0x59) and std.mem.startsWith(u8, raw[8..], &.{ 3, 2, 31, 40, 0xFD })) return .bandit_door;
    if (std.mem.startsWith(u8, raw, &.{ 0x3B, 3, 8, 2, 4, 0x36, 0x33, 0x11, 0x41, 0, 0x17, 0x41 }) and raw.len >= 0x1C and
        std.mem.eql(u8, &identity.sha256Hex(raw[0..0x1C]), "9993ff9b077f6494835c4c2f4e7545a75dc82b6caa7c1b9ac9648ef94d4f0300")) return .forest_gate;
    if (std.mem.startsWith(u8, raw, &.{ 0x0A, 10, 0x0A, 8, 8, 2, 102, 0x0B, 0, 0x12, 0, 118 }) and raw.len >= 0x69 and
        std.mem.eql(u8, &identity.sha256Hex(raw[0..0x69]), "ec3821bc9400591f7bf41b5f3e97bfd2e4c383d130c45d3a6ac5f0ce9c5409c8")) return .astral_reward;
    if (std.mem.startsWith(u8, raw, &.{ 0x0B, 2, 0x12, 0, 108, 0x1C, 0, 2, 34, 2, 0x0C, 0x17, 3 }) and raw.len >= 0x104 and
        std.mem.eql(u8, &identity.sha256Hex(raw[0..0x104]), "497da4efd2b0bcbbc2047b970a550fb5a1fa9b189d4f27f40eb316f17edb8419")) return .manor_escort;
    if (std.mem.startsWith(u8, raw, &.{ 0x10, 50, 17, 0x11, 0x80, 0, 0x11, 0, 2, 0x3B, 2, 8, 15 }) and raw.len >= 0x4A and
        std.mem.eql(u8, &identity.sha256Hex(raw[0..0x4A]), "6580a7c5857be0d673fddb57097071f82644d51b0846144f75f49baf3838131b")) return .krin_departure;
    if (std.mem.startsWith(u8, raw, &.{ 0x30, 7, 0, 1, 31, 7, 0, 2, 31, 7, 1, 1, 31 }) and raw.len >= 0x8A and
        std.mem.eql(u8, &identity.sha256Hex(raw[0..0x8A]), "5505fc1d7c2bc3017fcb623fba1e3e272fd3299caea3a4a2632e3f68b334fe41")) return .pannu_search;
    if (std.mem.startsWith(u8, raw, &.{ 0x10, 23, 22, 0x3B, 3, 8, 2, 4, 0x36 }) and raw.len >= 0x4D and
        std.mem.eql(u8, &identity.sha256Hex(raw[0..0x4D]), "e3907a28d431b573d5c32d885388bf5487d39d0bb814476c6a2674fc0195f871")) return .pannu_greeting;
    if (std.mem.startsWith(u8, raw, &.{ 0x10, 23, 14, 0x11, 0x80, 0, 0x11, 1, 2, 0x32, 0, 1, 3, 3 }) and raw.len >= 0xE3 and
        std.mem.eql(u8, &identity.sha256Hex(raw[0..0xE3]), "ec5e821a1965f0317b2065615833c57070984a9526cdf5c10abdeb8c783290c1")) return .pannu_departure;
    if (std.mem.startsWith(u8, raw, &.{ 0x11, 0x80, 0, 0x32, 0, 1, 2, 5, 0x32, 1, 3, 2, 5, 0x33 }) and raw.len >= 0x37 and
        std.mem.eql(u8, &identity.sha256Hex(raw[0..0x37]), "384e440bcb998b62fbedafc990628d97b1ec7985f1f510b70fe84ac9b23d5638")) return .soniere_entrance;
    if (std.mem.startsWith(u8, raw, &.{ 9, 0xC4, 1, 0x11, 0x80, 0, 0x32, 0, 1, 2, 5, 0x32, 1, 3 }) and raw.len >= 0x49 and
        std.mem.eql(u8, &identity.sha256Hex(raw[0..0x49]), "221be5a4dd60223c5668c515b02785cff74b725da107a18a32eb6e27986c7042")) return .soniere_entrance_reply;
    if (std.mem.startsWith(u8, raw, &.{ 0x41, 0x69, 9, 0xCD, 8, 0x11, 0x80, 0, 0x3B, 3, 8, 35, 1 })) {
        if ((raw.len >= 0x6D and std.mem.eql(u8, &identity.sha256Hex(raw[0..0x6D]), "9e00720a8034bd2283cc6504bbb593e157dac40334da411269fb70e2f86cec1d")) or
            (raw.len >= 0x32 and std.mem.eql(u8, &identity.sha256Hex(raw[0..0x32]), "e9805ea70ef715d9029bfab5e3758dec315e8405e43806bf28b31552837fea52"))) return .kalekka_watch;
    }
    if (std.mem.startsWith(u8, raw, &.{ 0x10, 31, 20, 0x0B, 0, 0x1C, 0, 0, 1, 2, 0x0C, 7, 13, 1 }) and raw.len >= 0xC6 and
        std.mem.eql(u8, &identity.sha256Hex(raw[0..0xC6]), "0a8fd69686a8d3c21611d0931a15f81a080f3973f7fc7a395931eea127809789")) return .shasarazade_entry;
    if (std.mem.startsWith(u8, raw, &.{ 0x10, 31, 30, 0x0B, 2, 0x1C, 0, 0, 0, 2, 0x0C, 0x32, 0x80, 6 }) and raw.len >= 0x6F and
        std.mem.eql(u8, &identity.sha256Hex(raw[0..0x6F]), "8dc025ebd53ca82751e7cfaa9a63fcdd322ba49157c59d5b285b7658cd7a700c")) return .shasarazade_watch;
    if (std.mem.startsWith(u8, raw, &.{ 0x10, 48, 38, 0x11, 0x80, 2, 0x3B, 4, 8, 2, 1, 35 }) and raw.len >= 0xE0 and
        std.mem.eql(u8, &identity.sha256Hex(raw[0..0xE0]), "074baa11a5dfd86638989b7e33448e72ccd4077ae8922fd14429f8daa56a6408")) return .seika_entrance;
    if (std.mem.startsWith(u8, raw, &.{ 0x10, 42, 41, 0x11, 0x80, 0, 0x11, 4, 2, 0x3B, 4, 8, 2, 1 })) {
        if ((raw.len >= 0xC1 and std.mem.eql(u8, &identity.sha256Hex(raw[0..0xC1]), "f9c3f8733262da65781b7ba9e2da8524390d0e3e26507a615e931f5129cbeee9")) or
            (raw.len >= 0xB6 and std.mem.eql(u8, &identity.sha256Hex(raw[0..0xB6]), "03a39395779b0bac7cfa646bfcab5ac410e9b51e97d1d2a36783d4e011c00859"))) return .seika_reunion;
    }
    if (std.mem.startsWith(u8, raw, &.{ 0x34, 1, 17, 0xFF, 0, 0, 0x32, 0x40 }) and raw.len >= 0x21 and
        std.mem.eql(u8, &identity.sha256Hex(raw[0..0x21]), "1eb06b71f1a628fe6cd53184c471fc6a97b25af8745837ab4274546ffbf9a30a")) return .capital_patrol_warning;
    return null;
}

pub fn galleryExitPrefix(raw: []const u8) bool {
    return std.mem.startsWith(u8, raw, &.{ 0x32, 0x80, 6, 0, 6, 1, 6, 0, 4, 1, 0, 1, 5, 0x33, 3 });
}

pub fn earlyManorProjection(scene: ?CallbackScene) bool {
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

pub fn kirovProjection(scene: ?CallbackScene) bool {
    return switch (scene orelse return false) {
        .kirov_arrival, .kirov_battle, .kirov_departure, .kirov_meeting, .kirov_recruit, .kirov_cups, .kirov_exit => true,
        else => false,
    };
}

pub fn warriorsProjection(scene: ?CallbackScene) bool {
    return scene == .warriors_hix or scene == .warriors_tengaar or scene == .warriors_reply or scene == .warriors_return;
}

pub fn lorimarProjection(scene: ?CallbackScene) bool {
    return scene == .lorimar_gate or scene == .lorimar_reply;
}

pub fn qlonProjection(scene: ?CallbackScene) bool {
    return scene == .qlon_release or scene == .qlon_orders or scene == .qlon_reply or scene == .qlon_exit;
}

pub fn fortressProjection(scene: ?CallbackScene) bool {
    return switch (scene orelse return false) {
        .fortress_search, .fortress_search_reply, .fortress_flight, .fortress_leave, .fortress_recruit => true,
        else => false,
    };
}

pub fn moraviaRecruit(scene: ?CallbackScene) bool {
    return scene == .moravia_kessler or scene == .moravia_ledon;
}

pub fn siegeProjection(scene: ?CallbackScene) bool {
    return switch (scene orelse return false) {
        .siege_arrival, .siege_greeting, .siege_actor_move, .siege_choice, .siege_briefing, .siege_departure, .siege_blocked_exit => true,
        else => false,
    };
}

pub fn siegeInitGuard(guard: []const u8) bool {
    return std.mem.startsWith(u8, guard, &.{ 7, 0xD3, 8, 8, 0xD3, 0x10, 6 });
}

pub fn manorRuneResidentPlacement(scene: ?CallbackScene, operands: []const u8) bool {
    // The rune scene moves the same three residents as the ambush.
    return scene == .manor_rune and operands.len == 3 and operands[0] < 3 and
        (operands[1] == 1 or operands[1] == 2);
}

pub fn callbackSceneSourceOnly(scene: CallbackScene, instruction: region.FieldInstruction) bool {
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
    if (scene == .gregminster_muster or scene == .gregminster_muster_reply or scene == .gregminster_closed_door) return switch (instruction.row.op) {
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
        0x4C => scene == .late_village_reply,
        0x1F, 0x45, 0x4A, 0x4B => scene == .seek_farewell,
        0x3D => instruction.callback == .cursor_only,
        else => false,
    };
}

pub fn hallArrival(raw: []const u8) bool {
    return std.mem.startsWith(u8, raw, &.{ 9, 0xD3, 0x20, 0x10, 19, 34, 0x11, 0x80, 0, 0x11, 0, 2 });
}

pub fn hallDepartureCallback(instruction: region.FieldInstruction) bool {
    // The reference retains the dialogue and exit, not either callback's
    // actor/camera playback. The graph decoder has verified both bodies.
    return instruction.callback == .cursor_only and
        (std.mem.eql(u8, instruction.row.operands, &.{ 0x0E, 12, 14 }) or
            std.mem.eql(u8, instruction.row.operands, &.{ 0x19, 5, 12, 11, 6, 20, 11 }));
}
