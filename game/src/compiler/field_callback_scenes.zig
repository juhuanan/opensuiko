//! Identify qualified callback scenes and decide which source staging instructions they omit.
const std = @import("std");
const region = @import("region.zig");
const identity = @import("identity.zig");

pub const Scene = enum {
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
    seek_scenery,
    castle_rescue_battle,
    castle_rescue_reply,
    castle_rescue_recruit,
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
    soniere_open,
    soniere_close,
    scouting_battle,
    scouting_party,
    scouting_order,
    scouting_recruit,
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
    lorimar_followup,
    warriors_hix,
    warriors_tengaar,
    warriors_return,
    kirov_arrival,
    kirov_battle,
    kirov_departure,
    kirov_cups,
    manor_rune,
    manor_ted_join,
    manor_party_join,
    manor_ted_choice,
    manor_reposition,
    manor_departure,
    gallery_rehearsal,
    entrance_party,
    entrance_warning,
    castle_founding,
    dock_transfer,
    dock_transfer_mode,
    castle_council_transfer,
    late_toran_departure,
    inn_early_reply,
    bandit_intro,
    bandit_door,
    forest_gate,
    astral_reward,
    manor_escort,
    krin_departure,
    shasarazade_entry,
    seika_entrance,
    kouan_exterior,
    palace_war,
    palace_war_prelude,
    palace_recruit_debug,
    gregminster_muster,
    milich_town_choice,
    capital_patrol_warning,
};

fn hasDigest(raw: []const u8, len: usize, digest: []const u8) bool {
    return raw.len >= len and std.mem.eql(u8, &identity.sha256Hex(raw[0..len]), digest);
}

fn matches(raw: []const u8, prefix: []const u8, len: usize, digest: []const u8) bool {
    return std.mem.startsWith(u8, raw, prefix) and hasDigest(raw, len, digest);
}

// These complete script spans include source-only staging. Only the
// listed operations are omitted; dialogue, flags, waits and exits still go
// through the normal graph projection. The graph checks callback bodies.
pub fn identify(raw: []const u8) ?Scene {
    if (matches(raw, &.{ 0x0B, 2, 0x12, 0, 98, 0x1C, 0, 3, 6, 2, 0x0C }, 0x5B, "e330badd5bdf10bace13924cb41790cd81fb4e6d9c0e36a3d0e49fc0fe72b5e9")) return .milich_town_choice;
    if (std.mem.startsWith(u8, raw, &.{ 0x0B, 2, 0x12, 0, 61, 0x1C, 0, 3 })) {
        if (hasDigest(raw, 0x22C, "4fa8f60c5682e438537ccb06770eab34002f5779c3ef0cf9aaba807b48c78b95")) return .mina_dance;
        if (hasDigest(raw, 0x1C5, "8878f95679685995b2f5b156c7b457bdaa4184cc13ce3cc9fb8107ad13829ddf")) return .mina_dance;
    }
    if (matches(raw, &.{ 9, 42, 64, 0x32, 0x80, 0, 20, 5, 0x32, 0, 0, 20, 5 }, 0x5D, "29e65181d3ece5d4d1099bee1e8124d0147578fdb68be7b8c0303d6461ab5f52")) return .gregminster_muster;
    if (matches(raw, &.{ 9, 0xC3, 4, 0x10, 23, 16, 0x11, 0x80, 0 }, 0x2DF, "3292990064a0d26787623c4272183b4663c58bf3ecf5f8eb5d21facce751e1e8")) return .kimberly_letter;
    if (matches(raw, &.{ 0x41, 0xF2, 0x2A, 0x3A, 9, 0x3A, 10 }, 0x7D, "3de1cd0c12f76a00c0c9d75a64c353e2e1319f290b086eec13725c73a000e251")) return .palace_war;
    if (matches(raw, &.{ 0x0A, 10, 0x48, 0x40, 0x41, 0xF2, 0x2A, 0x2B }, 0x58, "51468ddd1042f5d121804db491c32738e608f37f9d281069b217c32fd7bcec8c")) return .palace_war_prelude;
    if (matches(raw, &.{ 0x45, 0, 0x45, 1, 0x45, 2 }, 0xDD, "d15ea50e0a75c5da8251fa9662ba4e67a6fdd7b5b3a22acca9b3f94a1727cee9")) return .palace_recruit_debug;
    if (matches(raw, &.{ 0x10, 31, 45, 0x11, 0x80, 0, 0x11, 3, 2, 0x0B, 3, 0x12, 0, 15 }, 0x7B, "26b56d3303fb047743ebce9a42714e4394a2b91ac02c44f759e3e9a303b55f63") or
        matches(raw, &.{ 8, 0, 20, 0x41, 0x59, 0x0B, 4, 0x12, 0, 30, 0x1C, 0, 0, 79 }, 0x67, "cb144dd0b8d8fb78e511dcbe63436ac2109e359cb72f68286ad05f01e22c7c97")) return .kouan_exterior;
    if (matches(raw, &.{ 8, 0, 10, 0x17, 6 }, 0x4E, "38ae37acdf33a92c708f14fff3a107d55d77a006259301a3c01b1fa7abdd5274")) return .kouan_guard_scene;
    if (std.mem.startsWith(u8, raw, &.{ 0x10, 21, 15, 0x11, 0x80, 3, 0x11, 8, 1 })) {
        if (hasDigest(raw, 0x58, "004ce813dc5157cc1d3661d3d6544fb33038edf5f33657c19f53bd89528c2036")) return .kouan_rescue;
        if (hasDigest(raw, 0x4B, "09eae0ec494c23b3c081a4e8a06ee02aa649af85ee4ca777972d0c6d16f26823")) return .kouan_rescue;
    }
    if (matches(raw, &.{ 0x0A, 40, 8, 2, 100, 0x0A, 20 }, 0x4C, "18c61ac40fd14cacf07c5dc595d7f80c914cf53236422d82779ed38212582d98")) return .final_court_council;
    if (std.mem.startsWith(u8, raw, &.{ 0x4D, 3, 6, 1, 0x4D, 2, 6 }) and raw.len >= 0x93 and raw[0x92] == 0xFD and
        std.mem.eql(u8, &identity.sha256Hex(raw[0..0x92]), "e3cf92f5eb5880ad96bc9aa929eeea4581f105d379c7197613979605296110bd")) return .final_court_departure;
    if (std.mem.startsWith(u8, raw, &.{ 0x41, 25, 0x0A, 25, 0x0A, 15, 0x4D, 0, 5 }) and raw.len >= 0xB7) {
        const digest = identity.sha256Hex(raw[0..0xB7]);
        if (std.mem.eql(u8, &digest, "3240b31ca254876b73e4beba1062b5c2b8ec27e5710b01af0c37bfc6e6849983") or
            std.mem.eql(u8, &digest, "017092ac042f266c221685aef3575cb2c8359dcaa141b355d646e79d603d5020")) return .late_toran_departure;
    }
    if (matches(raw, &.{ 0x41, 0x69, 9, 0xCD, 4 }, 0x95, "3bd3212826efd4c6dff867e4cebff4e6efc553020e28e5758be8d6c7e97a3b4b")) return .village_departure;
    if (matches(raw, &.{ 9, 0xCD, 0x10, 0x42, 0x11 }, 0x129, "5bae888c89d1b29c61bd5751414e5df9e2296e91ee7e94b53061bcb9cac9b760")) return .village_return;
    if (matches(raw, &.{ 9, 0xD6, 4, 0x10, 19, 45 }, 0x13E, "6ab6ac6367181bdf8dbe4f50e663f903d4bd2e6b92bcbf5d342cf56959f40c43")) return .castle_staging;
    if (matches(raw, &.{ 0x41, 0x56, 9, 0xD6, 8 }, 0x1CE, "1687948aeba5ee2221ee06ffbf65481c522e3b14a287de7c701f7379417f6bdc")) return .castle_battle;
    if (matches(raw, &.{ 0x41, 0x59, 9, 0xD5, 1 }, 0x233, "1da7b5a02e0638bbf5bf491cc6412bb168a2648cd1ce3a59ae96aebf0a56c061")) return .late_village_arrival;
    if (matches(raw, &.{ 9, 0xD5, 2, 0x10, 23, 45 }, 0x142, "3c30115cec9f63ea9f2049cd39def05d926cf758583f293ba285a47731e8ad9f")) return .late_village_choice;
    if (matches(raw, &.{ 0x41, 0x96, 0, 0, 10, 11, 12, 1 }, 0x17, "658b5642912c0aee77be296a6b6d5088db545f2479a5f913e061bc5480855b7f")) return .late_village_reply;
    if (matches(raw, &.{ 9, 0xD2, 1, 9, 0xD2, 2, 0x3D }, 0x51, "b240f32a76678410431e4bfe76f14700f32165555a9b3c726a9af6882267dd49")) return .tigerwolf_terrace;
    for ([_]u8{ 0, 1 }, [_]u8{ 31, 23 }, [_]u8{ 6, 46 }) |facing, x, y| {
        if (std.mem.startsWith(u8, raw, &.{ 9, 0xD2, 1, 0x3D, 0x0B, 1, 0x80, facing, 0x30, 7, 0x80, 1, x, 7, 0x80, 2, y, 7, facing, 1, 0xFE, 7, facing, 2, 0xFE, 0x31, 0xFD })) return .tigerwolf_entry;
    }
    if (matches(raw, &.{ 9, 0xD2, 4, 0x10, 32, 23 }, 0xD4, "b99086b7e4f7dceb3a5248229c14b2681b2d3b8799517579767c985131a6b81d")) return .tigerwolf_meeting;
    if (matches(raw, &.{ 9, 0xD2, 8, 0x42, 0x13 }, 0xED, "6179e2f220ead4eeca0b2f15fc5e20d29a1140eef6cf89b2539a905963612f8c")) return .tigerwolf_flight;
    if (std.mem.startsWith(u8, raw, &.{ 0x29, 0xD2, 1, 0x3D, 0x0C, 0x80, 0, 0x3D, 0x0B, 0, 0x80, 0, 3, 0, 23, 52, 0xFD }) or
        std.mem.startsWith(u8, raw, &.{ 0x29, 0xD2, 1, 0x3D, 0x0C, 0x80, 2, 0x3D, 0x0B, 0, 0x80, 0, 3, 1, 0xFE, 0xFE, 0xFD })) return .tigerwolf_door;
    if (matches(raw, &.{ 0x30, 7, 0x80, 1, 0xFF, 7, 0x80, 2, 0xFF, 0x31, 0x3B, 3, 8, 21 }, 0x1A3, "0507dc5e73f12e950718cd1822fdb6d99ccb14c414600216b01a412cd3b53f63")) return .seek_rescue;
    if (matches(raw, &.{ 0x41, 0x68, 9, 0xCF, 0x10 }, 0x15B, "bd9df5914796bc23157766c4ff921b3447ae0c13334ba8259b38b48c26ba5b09")) return .seek_farewell;
    if (std.mem.startsWith(u8, raw, &.{ 0x30, 0x0F }) and raw.len >= 0x78 and raw[3] == 0x40) {
        const digest = identity.sha256Hex(raw[0..0x78]);
        for ([_][]const u8{
            "42dc5c487c39c042f5dfcc626952760033bf4c0109055afa6ebc959e8566bcc2",
            "5861768095784d32bbb601fc3d648f0e090ad47ae16aa5a142ace85c3a941465",
            "9f6bcc2bb1f0637d2e860f4849de4f8b83aee50fb907d7c075ec176485547c6d",
        }) |expected| if (std.mem.eql(u8, &digest, expected)) return .seek_scenery;
    }
    if (matches(raw, &.{ 9, 0xCE, 2, 0x10, 39, 45 }, 0x12F, "34741de790e31201353139bb899b1072c683fcf5a1935caf89fe735bab390302")) return .castle_rescue_battle;
    if (matches(raw, &.{ 9, 0xCE, 0x10, 0x3B, 4 }, 0x1D2, "1fa0865f68e9f0a5eb2053f0fa44c9df3e6ba5169b2054d0fa1acd9531e65c36")) return .castle_rescue_reply;
    if (matches(raw, &.{ 0x0B, 9, 0x12, 0, 107, 0x1C, 0, 2 }, 0x47, "a6bb56425933cba0d905a6803669d7bb874677db66d20f561b21a98116976681")) return .castle_rescue_recruit;
    if (matches(raw, &.{ 0x41, 0x28, 0x10, 38, 38, 0x11, 0x80, 2 }, 0x24, "06c0cd9719cd7b5b22be736490f261823930729deb41ee98bc3dda2aa308a60d")) return .castle_rescue_exit_warning;
    if (matches(raw, &.{ 9, 0xC2, 1, 0x10, 27, 18 }, 0x23C, "c0269fad864288cc92c857d48922c4a13255227ece77d867b00d6ddd4b4dc5ed")) return .hermitage_abduction;
    if (matches(raw, &.{ 0x17, 0x80, 0x12, 1, 8, 0x1C, 1, 1, 3 }, 0x1E, "9c64b2a63af8a028feafdb28187112614f11357887abb903002f035b525ba38c")) return .hermitage_boat;
    if (matches(raw, &.{ 9, 0xC7, 2, 0x10, 32, 36 }, 0x156, "03c38cf99d4011e81c2252b924d400de58bcbe4bf31cb08be529fffd322e4e2a")) return .moravia_gate;
    if (matches(raw, &.{ 9, 0xD3, 1, 7, 0x80, 1, 0xFE }, 0x88, "06fa143f40e1ebc57761639d21d248aec1f9ce095f2082102f19165fe71a6c9b")) return .siege_arrival;
    if (matches(raw, &.{ 9, 0xD3, 2, 0x11, 0x80, 0 }, 0x33, "c010306dddc313801ed565be0883eb79d541a99ca72becbd1a63ba375db7a237")) return .siege_greeting;
    if (matches(raw, &.{ 9, 0xD3, 4, 0x32, 3, 4 }, 0x1A, "a3258e440696392a9417ee03cecd1016e6d97b0b340816136e6e8cfae93903d2")) return .siege_actor_move;
    if (matches(raw, &.{ 9, 0xD3, 8, 0x10, 22, 55 }, 0xBA, "e99e33f031de2998f298114b18568d3f71afc3f1553d1929e0089d78d0cafa84")) return .siege_choice;
    if (matches(raw, &.{ 9, 0xD3, 0x40, 0x32, 5, 3 }, 0x1C2, "3be8bc12b28216afb65a550f9a9e683646acecf5d89e32890f0993c181f88b32")) return .siege_departure;
    if (matches(raw, &.{ 9, 0xC4, 4, 0x10, 9, 61 }, 0x48E, "ef6d38936e2f2041d38403fb6c2b4d3a955f9c2cfeab605277bb21083a3bc3bd")) return .soniere_escape;
    if (std.mem.startsWith(u8, raw, &.{ 9, 0xC4, 8, 0x10, 13, 58, 0x11, 0x80, 1, 0x40, 0xFE, 1, 14, 56, 0x0F, 0, 0x0A, 10, 0x41, 0xA6, 0x40, 0xFE, 3, 4, 48, 0x0F, 2, 0x10, 9, 57, 0xFD })) return .soniere_open;
    if (std.mem.startsWith(u8, raw, &.{ 0x29, 0xC4, 8, 0x10, 10, 58, 0x10, 13, 58, 0x11, 0x80, 1, 0x40, 0xFE, 0, 14, 56, 0x0F, 1, 0x0A, 10, 0x41, 0xA6, 0x40, 0xFE, 2, 4, 48, 0x0F, 3, 0x0A, 5, 0xFD })) return .soniere_close;
    if (matches(raw, &.{ 9, 0xC6, 4, 0x11, 0, 1 }, 0x63, "baa956700ca80eff77fbe69261c316d473e8373296067e556f3a4c714db40820")) return .scouting_battle;
    if (matches(raw, &.{ 9, 0xC6, 8, 0x0B, 0, 0x12, 0, 35 }, 0x2B6, "4f7cc99f52051b01b4917be79e5c0bc1ea1c1255f29c1812fa4f0632167a825c")) return .scouting_party;
    if (matches(raw, &.{ 9, 0xC6, 0x10, 0x0B, 3 }, 0x2B, "fd8fecb01f961782b38d02656fd5400980f06332358ea695ab268425a70aa284")) return .scouting_order;
    if (matches(raw, &.{ 0x0B, 8, 0x12, 0, 91 }, 0x2D, "a5550b8313e66cc06344d4ef6cf26bdb73d223fad2ca73f217996445102a31ae")) return .scouting_recruit;
    if (matches(raw, &.{ 9, 0xD1, 2, 0x10, 30, 43, 0x10, 26, 43 }, 0x3E6, "496ec206edee5d1bb573adabe4da269b60e8f1fc14f06a8a8e7adb6fc274b96a")) return .dragon_grass;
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
    if (matches(raw, &.{ 9, 0xD0, 0x10, 0x50, 1, 0x59 }, 0x7D, "17181acc91137fa1fd8cc4b34ce38d4725552ee99f5def3465ebe0489399e8af")) return .fortress_flight;
    if (matches(raw, &.{ 0x41, 0x53, 9, 0xD0, 0x20, 0x20, 29 }, 0xDF, "77e21d6b9938eced4fa3fe8cb4ca720b3fb3d1af1f4cb391f4fdb7b7ff19ebfe")) return .fortress_leave;
    if (matches(raw, &.{ 0x41, 0x4A, 9, 0xD0, 0x80, 9, 22, 8 }, 0x1EB, "578e7a67432ed3671a0ef80a88e816b2d692920fe10998e653f4b1062efe8780")) return .fortress_recruit;
    if (std.mem.startsWith(u8, raw, &.{ 9, 0xC5, 1, 0x10 })) {
        if (hasDigest(raw, 0x388, "1fa6074b8d0271ebc1e4b03f4cae143e84063d07982a8a45dc690de1fef60639")) return .qlon_release;
        if (hasDigest(raw, 0x387, "6730299fcd782ce38312bbd42ae83e9c79c2a851ad14e9e57d7ee417676b5660")) return .qlon_release;
    }
    if (matches(raw, &.{ 9, 0xC5, 4, 0x45, 0xFF, 75 }, 0x9E, "35ad6416fbece3749648ceee6dfb3d38db2a43ede0b654d5efeecf8b2764e15f")) return .qlon_orders;
    if (matches(raw, &.{ 9, 0xCA, 1, 0x10 }, 0x224, "9b0af482f7d53e3e906dbdf1af95d21af90997e53b54c1ba74c73d29178c6b96")) return .lorimar_gate;
    if (matches(raw, &.{ 9, 0xCA, 2, 0x10 }, 0xF7, "cecf3d1987ad90c49a0fb1dd39e0bf9b1e11a037953d42b42c8c73d77d86e0ea")) return .lorimar_reply;
    if (matches(raw, &.{ 0x10, 35, 55, 0x11, 0x80, 3 }, 0x8A, "2586e5a442880b04ada6cef7e9b04aa4ddfd93f682527d4c037072b5dab7e4cf")) return .lorimar_recruit;
    if ((matches(raw, &.{ 9, 0xCA, 8 }, 0x1F, "a5f756b12e79a9e165560cf72d37d85a6f2216bc3b0a432a2937a033c823d9f8")) or
        (matches(raw, &.{ 0x41, 0x19, 9, 0xCA, 0x10 }, 0x2A, "d307adef367574f05134e932d5f8f0e7ded5964be79c2da923ed201e7ad3087a")) or
        (matches(raw, &.{ 9, 0xCA, 4, 0x0B, 5 }, 0x52, "aaee6208f5395ff83552267f3458a3febef58ff55901f8fe439944fb890dec9a"))) return .lorimar_followup;
    if (matches(raw, &.{ 9, 0xCE, 1, 0x42, 22 }, 0x4B2, "fc0a1ed03aec9a7f04758f2677bd06249eafdc48edd56c222b283bbbb23a6db3")) return .warriors_hix;
    if (matches(raw, &.{ 0x41, 0x53, 9, 0xCE, 4 }, 0x218, "37986f2b5b77cf0bc8e238ee447acb80e6eb97a635b5516ae61e93925187414e")) return .warriors_tengaar;
    if (std.mem.startsWith(u8, raw, &.{ 0x29, 0xCE, 0x20, 9, 0xDD, 0x80, 0x41, 0x18, 0x42, 0x14, 3, 0xFC, 2, 1, 31, 58, 0xFD })) return .warriors_return;
    if (matches(raw, &.{ 9, 0xCB, 1, 0x10, 42, 64 }, 0x1BD, "7d1e1adfc9a147bac50b7d8e299d09b618de966e80bd81d64787f1842a54cabf")) return .kirov_arrival;
    if (matches(raw, &.{ 0x41, 0x4E, 9, 0xCB, 0x40 }, 0x194, "2f184e2bd6664f0ef141431fbd28d5b7d2c39d02532f58e7403d3f93227f7edb")) return .kirov_battle;
    if (matches(raw, &.{ 9, 0xCC, 4, 8, 0, 10 }, 0x115, "f22ca005429755d498a5895e8ce9d0bed75c769d6a810bc4a9cf9b40db64f26e")) return .kirov_departure;
    if (matches(raw, &.{ 0x0B, 39, 0x12, 0, 103 }, 0x15, "eb09a634a49458a1981bd767a3af5e64f9d2ef988389e112724777a902d004d7")) return .kirov_cups;
    for ([_]struct { prefix: []const u8, len: usize, digest: []const u8, scene: Scene }{
        .{ .prefix = &.{ 0x32, 1, 2, 2, 0, 0, 5, 0x33 }, .len = 0x325, .digest = "1c279ea993616684a279fc27450f08d2ed8dc3f2dd343fd5449cb7c200769de3", .scene = .manor_rune },
        .{ .prefix = &.{ 6, 1, 4, 1, 6, 0x0B, 4 }, .len = 0x57, .digest = "6934c1481047954f170255e5da160446fbf61fe64e153876c9c43c5bc4d2afde", .scene = .manor_ted_join },
        .{ .prefix = &.{ 9, 1, 0x20, 0x0B, 1, 0x12, 0, 6 }, .len = 0x9B, .digest = "4b57edb4be08db1fd1be6c413f611bafaf8fc6597baa161904372eb0656c114f", .scene = .manor_party_join },
        .{ .prefix = &.{ 0x41, 0x50, 0x10, 23, 36, 0x11, 0x80, 2 }, .len = 0x180, .digest = "e25fd7decbfdcb110855f36bba058d57453c6ae66702d8b41bfddef674e2e940", .scene = .manor_ted_choice },
        .{ .prefix = &.{ 0x0A, 10, 0x17, 4, 0x12, 1, 108 }, .len = 0xC5, .digest = "b62acc00e7d67fa633855467f299b3645e058306a847271db997449321354a04", .scene = .manor_reposition },
        .{ .prefix = &.{ 0x10, 23, 36, 0x0A, 10, 0x17, 5 }, .len = 0x1F4, .digest = "b05735af4fe7eba6c6dce30b381dfd9c387e4d639decc1629fec600abdffc6bb", .scene = .manor_departure },
    }) |witness| {
        if (matches(raw, witness.prefix, witness.len, witness.digest)) return witness.scene;
    }
    if (matches(raw, &.{ 0x10, 42, 44, 0x11, 0x80, 3, 0x3B, 3, 8, 15, 23 }, 0x6F, "541b89a570745ba20933b72d531e6f9d835955915e8959f62993425c4bded414")) return .gallery_rehearsal;
    if (matches(raw, &.{ 0x10, 22, 21, 0x11, 0x80, 2, 0x3B, 5, 8, 2, 1, 35, 109 }, 0x8A, "f079c460390f9e088e8fc65cbb6b25e789725d4ebcfc35df977cf349b2f3f285")) return .entrance_party;
    if (std.mem.startsWith(u8, raw, &.{ 0, 0, 10, 10, 10, 1, 4, 0, 9, 2, 1, 0, 0xFD })) return .entrance_warning;
    if (matches(raw, &.{ 0x0A, 10, 0x32, 0, 4, 1, 0, 7, 1, 3, 5, 0x33 }, 0x127, "f54f1c9acc74aa96a04ec556abc29a9a78f710afb6ecc582f0410f0f72f511df")) return .castle_founding;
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
    if (matches(raw, &.{ 0x17, 0, 0x12, 1, 46, 0x1C, 1, 4, 0 }, 0x28, "23ec67744501843a036a0f9763ab1fa0b00a16493f0bb3b4350ca69d93349b91")) return .inn_early_reply;
    if (matches(raw, &.{ 0x10, 47, 82, 0x3B, 4, 8, 2, 1, 35 }, 0x70, "7acf9be54703a350a32bba28dc6c2ac547a2f8cdbde650349557531ce87bec2b")) return .bandit_intro;
    if (raw.len >= 13 and std.mem.startsWith(u8, raw, &.{ 0x11, 0x80, 0, 0x0E, 0x0A, 2, 0x41 }) and
        (raw[7] == 6 or raw[7] == 0x59) and std.mem.startsWith(u8, raw[8..], &.{ 3, 2, 31, 40, 0xFD })) return .bandit_door;
    if (matches(raw, &.{ 0x3B, 3, 8, 2, 4, 0x36, 0x33, 0x11, 0x41, 0, 0x17, 0x41 }, 0x1C, "9993ff9b077f6494835c4c2f4e7545a75dc82b6caa7c1b9ac9648ef94d4f0300")) return .forest_gate;
    if (matches(raw, &.{ 0x0A, 10, 0x0A, 8, 8, 2, 102, 0x0B, 0, 0x12, 0, 118 }, 0x69, "ec3821bc9400591f7bf41b5f3e97bfd2e4c383d130c45d3a6ac5f0ce9c5409c8")) return .astral_reward;
    if (matches(raw, &.{ 0x0B, 2, 0x12, 0, 108, 0x1C, 0, 2, 34, 2, 0x0C, 0x17, 3 }, 0x104, "497da4efd2b0bcbbc2047b970a550fb5a1fa9b189d4f27f40eb316f17edb8419")) return .manor_escort;
    if (matches(raw, &.{ 0x10, 50, 17, 0x11, 0x80, 0, 0x11, 0, 2, 0x3B, 2, 8, 15 }, 0x4A, "6580a7c5857be0d673fddb57097071f82644d51b0846144f75f49baf3838131b")) return .krin_departure;
    if (matches(raw, &.{ 0x10, 31, 20, 0x0B, 0, 0x1C, 0, 0, 1, 2, 0x0C, 7, 13, 1 }, 0xC6, "0a8fd69686a8d3c21611d0931a15f81a080f3973f7fc7a395931eea127809789")) return .shasarazade_entry;
    if (matches(raw, &.{ 0x10, 48, 38, 0x11, 0x80, 2, 0x3B, 4, 8, 2, 1, 35 }, 0xE0, "074baa11a5dfd86638989b7e33448e72ccd4077ae8922fd14429f8daa56a6408")) return .seika_entrance;
    if (matches(raw, &.{ 0x34, 1, 17, 0xFF, 0, 0, 0x32, 0x40 }, 0x21, "1eb06b71f1a628fe6cd53184c471fc6a97b25af8745837ab4274546ffbf9a30a")) return .capital_patrol_warning;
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
            .castle_battle, .castle_staging, .dragon_grass, .kirov_departure, .seek_scenery, .tigerwolf_meeting, .village_departure, .village_return => true,
            else => false,
        },
        0x40 => switch (scene) {
            .castle_battle, .castle_staging, .gallery_rehearsal, .late_village_arrival, .seek_scenery, .siege_departure, .village_departure, .village_return => true,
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
            .final_court_departure, .kouan_rescue, .late_toran_departure, .castle_council_transfer, .manor_departure, .dragon_grass, .village_departure, .village_return, .late_village_choice, .tigerwolf_terrace, .tigerwolf_flight, .castle_battle => true,
            .warriors_hix => args[0] != 5 and args[0] != 6,
            else => warriorsProjection(scene) or fortressProjection(scene),
        },
        0x43 => scene == .lorimar_followup or
            ((scene == .scouting_order or scene == .qlon_orders) and std.mem.eql(u8, args, &.{ 0xFF, 3 })),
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
