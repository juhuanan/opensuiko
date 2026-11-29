//! Native P4 battle core compiler: emits `floor.png`, `ground.png`, `actors.png`,
//! and `trial_core.zon` (`suikoden-battle-trial/46`) directly from the disc.
//!
//! Covers everything in the canonical battle trial packet except Phase 2B
//! actor-VM unite data (`unites.zon`, `unite_graphics`, `party[*].unite_scenes`).
const std = @import("std");
const area_art = @import("area_art.zig");
const battle_art = @import("battle_art.zig");
const battle_combat = @import("battle_combat_actors.zig");
const battle_enemy_specials = @import("battle_enemy_specials.zig");
const battle_ground = @import("battle_ground.zig");
const battle_sections = @import("battle_sections.zig");
const battle_spell_assets = @import("battle_spell_assets.zig");
const battle_systems = @import("battle_systems.zig");
const battle_trial_graphics = @import("battle_trial_graphics.zig");
const catalog = @import("catalog.zig");
const characters = @import("characters.zig");
const char_content = @import("character_content");
const disc = @import("disc.zig");
const items = @import("items.zig");
const item_tables = @import("item_tables.zig");
const item_ids = @import("item_ids.zig");
const magic = @import("magic.zig");
const png = @import("rgba_png.zig");
const prep_content = @import("preparation_content");
const preparation = @import("preparation.zig");
const region = @import("region.zig");
const text = @import("text.zig");
const zon = @import("zon_fmt.zig");

const area_base: u32 = 0x80080000;
const room_base: u32 = 0x80010000;
const va2_dir_va: u32 = 0x80050604;

const Affinity = enum { neutral, weak, resistant, immune };
const Element = enum { fire, water, earth, lightning, wind };
const WeaponRange = enum { short, medium, long };
const TargetPolicy = enum { random, front_first, any_row };
const ActionPolicy = enum {
    attack,
    ant_double_strike,
    rabbit,
    roc,
    commander,
    front_projectile,
    source_melee,
    unsupported,
    source_magic,
    source_projectile,
    source_commander,
    source_rabbit,
    source_ninja,
    source_dagon,
    source_whip_wolf,
    source_holly_fairy,
    source_sorcerer,
    source_siren,
    source_earth_golem,
    source_creeper,
    source_shadow_man,
    source_mirage_f,
    source_mirage_h,
};
const Music = battle_systems.EncounterMusic;
const RewardPolicy = enum { standard, none };
const Row = enum { front, back };

const affinity_names = [4]Affinity{ .neutral, .weak, .resistant, .immune };
const element_names = [5]Element{ .fire, .water, .earth, .lightning, .wind };

const InitialHeroSpec = struct {
    cid: u32,
    id: []const u8,
    name: []const u8,
    hp: u16,
    atk: u16,
    def: u16,
    skl: u16,
    spd: u16,
    mgc: u16,
    rune: ?[]const u8,
};

const initial_six = [_]InitialHeroSpec{
    .{ .cid = 8, .id = "hero", .name = "Hero", .hp = 100, .atk = 35, .def = 23, .skl = 28, .spd = 24, .mgc = 65, .rune = "fire" },
    .{ .cid = 2, .id = "gremio", .name = "Gremio", .hp = 120, .atk = 31, .def = 27, .skl = 24, .spd = 20, .mgc = 145, .rune = "flowing" },
    .{ .cid = 6, .id = "pahn", .name = "Pahn", .hp = 150, .atk = 41, .def = 28, .skl = 22, .spd = 18, .mgc = 9, .rune = "boar" },
    .{ .cid = 35, .id = "viktor", .name = "Viktor", .hp = 155, .atk = 44, .def = 26, .skl = 21, .spd = 20, .mgc = 16, .rune = null },
    .{ .cid = 38, .id = "yam_koo", .name = "Yam Koo", .hp = 105, .atk = 33, .def = 24, .skl = 29, .spd = 26, .mgc = 115, .rune = "wind" },
    .{ .cid = 32, .id = "tai_ho", .name = "Tai Ho", .hp = 110, .atk = 36, .def = 24, .skl = 28, .spd = 27, .mgc = 14, .rune = null },
};

const mid_party_order = [_][]const u8{
    "liukan", "fukien",  "kai",
    "eileen", "lepant",  "tengaar",
    "hix",    "eikei",   "morgan",
    "ronnie", "meg",     "juppo",
    "kasumi", "valeria",
};

const unite_alpha_tail = [_][]const u8{
    "alen", "anji",     "camille",  "cleo",     "flik",     "fu_su_lu", "fuma",    "futch",
    "gen",  "gon",      "grenseal", "humphrey", "kage",     "kamandol", "kanak",   "kirkis",
    "krin", "kuromimi", "leonardo", "mace",     "meese",    "milia",    "moose",   "mose",
    "rubi", "sansuke",  "sheena",   "sonya",    "stallion", "sydonia",  "sylvina", "varkas",
};

const ranged_empty_attack_ids = [_][]const u8{
    "eileen", "tengaar", "meg", "juppo", "cleo", "fuma", "kage", "kirkis", "krin", "rubi", "stallion", "sydonia", "sylvina",
};

const PartyStats = struct {
    attack: u16,
    defense: u16,
    skill: u16,
    speed: u16,
    magic: u16,
    luck: u16,
};

const EnemyStats = struct {
    attack: u16,
    defense: u16,
    skill: u16,
    speed: u16,
    magic: u16,
    luck: u16,
};

const TimedPoseFrame = battle_trial_graphics.TimedPoseFrame;

const WeaponInfo = struct {
    initial_level: u8,
    names: [16][]const u8,
    powers: [16]u16,
    upgrade_costs: [16]u32,
    element: ?Element = null,
};

const PartyProfile = struct {
    id: []const u8,
    name: []const u8,
    max_hp: u16,
    level: u8,
    growth: [6]u16,
    stats: PartyStats,
    sprite: battle_art.PackedPose,
    foot_offset_y: i32,
    attack: []TimedPoseFrame,
    motion: ?battle_art.Motion,
    rune: ?[]const u8 = null,
    weapon_range: WeaponRange,
    cast: ?[]TimedPoseFrame = null,
    cast_impact: ?u32 = null,
    revival_art: battle_art.RevivalArt,
    item_art: battle_art.ItemArt,
    rune_locked: bool,
    weapon: WeaponInfo,
    unite_scenes: []battle_trial_graphics.UniteScene = &.{},
};

const DropEntry = struct {
    item: ?item_ids.Id,
    uses: u32,
    rate: u8,
    identified: ?bool = null,
};

const Affinities = struct {
    fire: Affinity,
    water: Affinity,
    earth: Affinity,
    lightning: Affinity,
    wind: Affinity,
};

const DodgeInfo = struct {
    animation: i16,
    back: battle_art.Leap,
    ready_wait: i16,
    retreat: battle_art.Leap,
};

const EnemyProfile = struct {
    id: []const u8,
    name: []const u8,
    max_hp: u16,
    level: u8,
    money: i32,
    stats: EnemyStats,
    sprite: battle_art.PackedPose,
    foot_offset_y: ?i32 = null,
    attack: []TimedPoseFrame,
    motion: ?battle_art.Motion = null,
    affinities: Affinities,
    fire_affinity: Affinity,
    other_affinity: Affinity,
    death_immune: bool,
    airborne: bool,
    target_policy: TargetPolicy,
    action_policy: ActionPolicy,
    dodges_attacks: ?bool = null,
    unavoidable_attack: ?bool = null,
    drops: ?[3]DropEntry = null,
    knockout_ticks: ?u32 = null,
    effect_offset: ?[2]i16 = null,
    dodge: ?DodgeInfo = null,
};

const SceneryEntry = struct {
    sprite: battle_art.PackedPose,
    position: battle_ground.WorldVec,
};

const Ground = struct {
    across: u16,
    down: u16,
    vertices: []const battle_ground.WorldVec,
    tiles: []const u16,
};

const Battlefield = struct {
    id: []const u8,
    ground: Ground,
    ground_atlas: area_art.Rect,
    scenery: []SceneryEntry,
};

const ScriptedFinish = struct {
    after_round: u16,
    wait_ticks: u16,
};

const Encounter = struct {
    id: []const u8,
    title: []const u8,
    enemies: []const []const u8,
    experience_per_member: u16,
    positions: []const battle_ground.WorldVec,
    source_slots: []const u8,
    escape_allowed: bool,
    enemy_rows: []const Row = &.{},
    battlefield: ?[]const u8 = null,
    music: ?Music = null,
    bribe_cost: ?u32 = null,
    reward_policy: RewardPolicy = .standard,
    scripted_finish: ?ScriptedFinish = null,
};

const CatalogueItem = struct {
    id: []const u8,
    slot: ?[]const u8 = null,
};

const CatalogueSeed = struct {
    hp: u16 = 0,
    max_hp: u16,
    level: u8,
    experience: u32 = 0,
    stats: [6]u16,
    status: []const u8 = "healthy",
    source_status: u8 = 0,
    charges: [4]u16 = @splat(0),
    inventory: []const CatalogueItem = &.{},
    rune_locked: bool = false,
    rune_name: ?[]const u8 = null,
};

const CatalogueCharacter = struct {
    id: []const u8,
    name: []const u8,
    source_character_id: u32,
    resource: []const u8,
    growth: [6]u16,
    seed: CatalogueSeed,
};

const Catalogue = struct {
    schema: []const u8 = "suikoden-party-source-facts/1",
    characters: []const CatalogueCharacter,
};

/// Parses the tracked party catalogue from either its legacy JSON form or the
/// native ZON form, so the compiler accepts both during the asset cutover.
fn parseCatalogue(allocator: std.mem.Allocator, bytes: []const u8) !Catalogue {
    const trimmed = std.mem.trimStart(u8, bytes, " \t\r\n");
    if (trimmed.len > 0 and trimmed[0] == '.') {
        const parsed = try zon.parseFromSlice(Catalogue, allocator, bytes, .{ .ignore_unknown_fields = true });
        return parsed.value;
    }
    const parsed = try std.json.parseFromSlice(Catalogue, allocator, bytes, .{ .allocate = .alloc_always, .ignore_unknown_fields = true });
    return parsed.value;
}

const RoomGroup = struct {
    rooms: []const []const u8,
    rate: u8,
    counter_threshold: u8,
    encounters: []const []const u8,
};

const ProvenanceDocument = struct {
    schema: []const u8,
    disc_encounters: struct { room_groups: []const RoomGroup },
};

const TrialDocument = struct {
    schema: []const u8,
    atlas: []const u8,
    background: []const u8,
    party: []PartyProfile,
    enemies: []EnemyProfile,
    encounters: []Encounter,
    party_positions: [6]battle_ground.WorldVec,
    formation_slots: [6]battle_ground.WorldVec,
    sprite_scale: f64,
    scenery: []SceneryEntry,
    ground: Ground,
    camera: battle_ground.Camera,
    systems: battle_systems.Systems,
    protection: battle_systems.Protection,
    initial_party: [6][]const u8,
    unite_graphics: []battle_trial_graphics.UniteGraphic,
    medicine_timings: []battle_systems.MedicineTiming,
    round_start: battle_systems.RoundStart,
    battlefields: []Battlefield,
};

const DiscFileCache = battle_combat.DiscFileCache;

fn readU16(data: []const u8, off: usize) u16 {
    return std.mem.readInt(u16, data[off..][0..2], .little);
}

fn readI16(data: []const u8, off: usize) i16 {
    return std.mem.readInt(i16, data[off..][0..2], .little);
}

fn readU32(data: []const u8, off: usize) u32 {
    return std.mem.readInt(u32, data[off..][0..4], .little);
}

fn containsStr(slice: []const []const u8, needle: []const u8) bool {
    for (slice) |s| if (std.mem.eql(u8, s, needle)) return true;
    return false;
}

fn toFrames(allocator: std.mem.Allocator, frames: []const battle_art.TimedPoseFrame) ![]TimedPoseFrame {
    const out = try allocator.alloc(TimedPoseFrame, frames.len);
    for (frames, out) |f, *dst| {
        dst.* = .{ .pose = f.pose, .ticks = f.ticks, .source_pose = f.source_pose };
    }
    return out;
}

fn buildNamedClip(
    allocator: std.mem.Allocator,
    data: []const u8,
    section: usize,
    art: battle_art.SectionArt,
    index: usize,
    atlas: *battle_art.SpriteAtlas,
) !battle_art.NamedClip {
    return battle_art.namedClip(allocator, data, section, art, index, atlas);
}

fn isLowerAlnum(c: u8) bool {
    return (c >= 'a' and c <= 'z') or (c >= '0' and c <= '9');
}

fn slugify(allocator: std.mem.Allocator, raw: []const u8) ![]const u8 {
    const trimmed = std.mem.trim(u8, raw, " \t\r\n");
    var buf: std.ArrayList(u8) = .empty;
    var prev_us = false;
    for (trimmed) |c| {
        const lc = std.ascii.toLower(c);
        if (isLowerAlnum(lc)) {
            try buf.append(allocator, lc);
            prev_us = false;
        } else if (!prev_us and buf.items.len > 0) {
            try buf.append(allocator, '_');
            prev_us = true;
        }
    }
    while (buf.items.len > 0 and buf.items[buf.items.len - 1] == '_') _ = buf.pop();
    if (buf.items.len == 0) return "enemy";
    return buf.toOwnedSlice(allocator);
}

fn decodeMoney(raw_rec: []const u8) i32 {
    const encoded = readI16(raw_rec, 52);
    if (encoded & 1 != 0) {
        return @divTrunc(@as(i32, encoded), 10) * 100;
    }
    return encoded;
}

const DropTableEntry = struct {
    id: item_ids.Id,
    uses: u32,
    identified: bool,
};

fn buildDropTable(allocator: std.mem.Allocator, tables: item_tables.Output) ![256]?DropTableEntry {
    var out: [256]?DropTableEntry = @splat(null);
    for (tables.tables.items) |it| {
        if (it.id == 90 or it.id == 179) continue;
        const eq = it.flags & 0xE0;
        const tier = it.flags & 0x7000;
        const usable = (it.flags & 8) != 0;
        out[it.id] = .{
            .id = std.meta.stringToEnum(item_ids.Id, try items.stableId(allocator, it.name)) orelse return error.UnsupportedEnemyDropItem,
            .uses = if (eq == 0 and tier == 0 and usable) @as(u32, it.kind & 255) else 0,
            .identified = tier == 0,
        };
    }
    return out;
}

fn buildDrops(
    raw_rec: []const u8,
    drop_table: *const [256]?DropTableEntry,
    include_identified: bool,
) !?[3]DropEntry {
    var out: [3]DropEntry = undefined;
    for (0..3) |i| {
        const item_id = raw_rec[54 + 2 * i];
        const rate = raw_rec[55 + 2 * i];
        if (item_id == 0) {
            out[i] = .{
                .item = null,
                .uses = 0,
                .rate = rate,
                .identified = if (include_identified) true else null,
            };
        } else {
            const d = drop_table[item_id] orelse return error.UnsupportedEnemyDropItem;
            out[i] = .{
                .item = d.id,
                .uses = d.uses,
                .rate = rate,
                .identified = if (include_identified) d.identified else null,
            };
        }
    }
    return out;
}

fn decodeTextRaw(allocator: std.mem.Allocator, raw: []const u8, len: usize) ![]const u8 {
    return text.decodeText(allocator, raw[0..@min(len, raw.len)], 0);
}

fn decodeTextTrim(allocator: std.mem.Allocator, raw: []const u8, len: usize) ![]const u8 {
    const res = try decodeTextRaw(allocator, raw, len);
    return std.mem.trim(u8, res, " \t\r\n");
}

fn buildAffinities(raw_rec: []const u8) Affinities {
    return .{
        .fire = affinity_names[raw_rec[32]],
        .water = affinity_names[raw_rec[33]],
        .earth = affinity_names[raw_rec[34]],
        .lightning = affinity_names[raw_rec[35]],
        .wind = affinity_names[raw_rec[36]],
    };
}

const EnemySpec = struct {
    area_path: []const u8,
    base: u32,
    rec_va: u32,
    stable_id: []const u8,
    anim_indices: ?[]const usize = null,
    target_policy: TargetPolicy = .front_first,
};

const AreaEnemySpecList = struct {
    const holly_boy_anims = [_]usize{ 0, 1, 2, 3, 4, 5, 6, 7, 8, 10, 12 };

    const route_specs = [_]EnemySpec{
        .{ .area_path = "DATA/02_AREA.B/VB1.BIN", .base = room_base, .rec_va = 0x80051F50, .stable_id = "vb1_soldier_1" },
        .{ .area_path = "DATA/02_AREA.B/VB1.BIN", .base = room_base, .rec_va = 0x800530F0, .stable_id = "vb1_soldier_2" },
        .{ .area_path = "DATA/01_AREA.A/VA3.BIN", .base = room_base, .rec_va = 0x800699B4, .stable_id = "va3_soldier_1", .target_policy = .any_row },
        .{ .area_path = "DATA/01_AREA.A/VA3.BIN", .base = room_base, .rec_va = 0x8006AE08, .stable_id = "va3_soldier_2" },
        .{ .area_path = "DATA/01_AREA.A/VA3.BIN", .base = room_base, .rec_va = 0x8006BFA8, .stable_id = "va3_soldier_3" },
        .{ .area_path = "DATA/01_AREA.A/VA8.BIN", .base = room_base, .rec_va = 0x8004A5C4, .stable_id = "va8_slasher_rabbit" },
        .{ .area_path = "DATA/01_AREA.A/VA8.BIN", .base = room_base, .rec_va = 0x8004BDE4, .stable_id = "va8_giant_snail" },
        .{ .area_path = "DATA/01_AREA.A/VA8.BIN", .base = room_base, .rec_va = 0x80048CC8, .stable_id = "va8_killer_slime" },
        .{ .area_path = "DATA/01_AREA.A/VA2.BIN", .base = room_base, .rec_va = 0x8005D220, .stable_id = "va2_captain" },
        .{ .area_path = "DATA/01_AREA.A/VA4.BIN", .base = room_base, .rec_va = 0x80076588, .stable_id = "va4_holly_boy", .anim_indices = &holly_boy_anims },
        .{ .area_path = "DATA/01_AREA.A/VA4.BIN", .base = room_base, .rec_va = 0x80074A24, .stable_id = "va4_furfur" },
        .{ .area_path = "DATA/01_AREA.A/VA4.BIN", .base = room_base, .rec_va = 0x800775DC, .stable_id = "va4_golem" },
        .{ .area_path = "DATA/01_AREA.A/VA7.BIN", .base = room_base, .rec_va = 0x8006500C, .stable_id = "va7_soldier_ant" },
        .{ .area_path = "DATA/01_AREA.A/VA7.BIN", .base = room_base, .rec_va = 0x8006632C, .stable_id = "va7_bandit_lv5a" },
        .{ .area_path = "DATA/01_AREA.A/VA7.BIN", .base = room_base, .rec_va = 0x80067578, .stable_id = "va7_bandit_lv7" },
        .{ .area_path = "DATA/01_AREA.A/VA7.BIN", .base = room_base, .rec_va = 0x80068A78, .stable_id = "va7_bandit_lv5b" },
        .{ .area_path = "DATA/01_AREA.A/VA7.BIN", .base = room_base, .rec_va = 0x80069E8C, .stable_id = "va7_black_wild_boar" },
        .{ .area_path = "DATA/01_AREA.A/VA7.BIN", .base = room_base, .rec_va = 0x8006BE68, .stable_id = "va7_queen_ant" },
        .{ .area_path = "DATA/01_AREA.A/VA7.BIN", .base = room_base, .rec_va = 0x8006ED18, .stable_id = "va7_varkas" },
        .{ .area_path = "DATA/01_AREA.A/VA7.BIN", .base = room_base, .rec_va = 0x8007005C, .stable_id = "va7_sydonia" },
        .{ .area_path = "DATA/02_AREA.B/VB6.BIN", .base = room_base, .rec_va = 0x8006F3FC, .stable_id = "vb6_holly_spirit", .target_policy = .any_row },
        .{ .area_path = "DATA/02_AREA.B/VB6.BIN", .base = room_base, .rec_va = 0x800716E0, .stable_id = "vb6_holly_boy", .anim_indices = &holly_boy_anims },
        .{ .area_path = "DATA/02_AREA.B/VB3.BIN", .base = room_base, .rec_va = 0x80071FB4, .stable_id = "vb3_robot_soldier_1" },
        .{ .area_path = "DATA/02_AREA.B/VB3.BIN", .base = room_base, .rec_va = 0x800734EC, .stable_id = "vb3_robot_soldier_2" },
    };
};

const BattlefieldSpec = struct {
    id: []const u8,
    area_path: []const u8,
    dir_off: usize,
    base: u32,
    has_scenery: bool = false,
    fix_va4: bool = false,
};

const fixed_battlefields = [_]BattlefieldSpec{
    .{ .id = "vb1_school", .area_path = "DATA/02_AREA.B/VB1.BIN", .dir_off = 0x3A2F8, .base = room_base },
    .{ .id = "va3_raid", .area_path = "DATA/01_AREA.A/VA3.BIN", .dir_off = 0x51EF8, .base = room_base },
    .{ .id = "va8_ord", .area_path = "DATA/01_AREA.A/VA8.BIN", .dir_off = 0x2A8DC, .base = room_base },
    .{ .id = "va2_rescue", .area_path = "DATA/01_AREA.A/VA2.BIN", .dir_off = 0x405B0, .base = room_base },
    .{ .id = "world_b", .area_path = "DATA/02_AREA.B/B_DATA.BIN", .dir_off = 0x16B0C, .base = area_base, .has_scenery = true },
    .{ .id = "va4_ord", .area_path = "DATA/01_AREA.A/VA4.BIN", .dir_off = 0x5B5A8, .base = room_base, .has_scenery = true, .fix_va4 = true },
    .{ .id = "va7_ord1", .area_path = "DATA/01_AREA.A/VA7.BIN", .dir_off = 0x3422C, .base = room_base },
    .{ .id = "va7_ord2", .area_path = "DATA/01_AREA.A/VA7.BIN", .dir_off = 0x34248, .base = room_base },
    .{ .id = "va7_r9", .area_path = "DATA/01_AREA.A/VA7.BIN", .dir_off = 0x5BDF8, .base = room_base },
    .{ .id = "vb6_ord", .area_path = "DATA/02_AREA.B/VB6.BIN", .dir_off = 0x63D1C, .base = room_base },
    .{ .id = "vb3_wheel", .area_path = "DATA/02_AREA.B/VB3.BIN", .dir_off = 0x67DC0, .base = room_base },
};

const world_data_files = [_]struct { letter: u8, id: []const u8, path: []const u8 }{
    .{ .letter = 'a', .id = "world_a", .path = "DATA/01_AREA.A/A_DATA.BIN" },
    .{ .letter = 'b', .id = "world_b", .path = "DATA/02_AREA.B/B_DATA.BIN" },
    .{ .letter = 'c', .id = "world_c", .path = "DATA/06_AREA.C/C_DATA.BIN" },
    .{ .letter = 'd', .id = "world_d", .path = "DATA/07_AREA.D/D_DATA.BIN" },
    .{ .letter = 'e', .id = "world_e", .path = "DATA/08_AREA.E/E_DATA.BIN" },
    .{ .letter = 'f', .id = "world_f", .path = "DATA/09_AREA.F/F_DATA.BIN" },
    .{ .letter = 'g', .id = "world_g", .path = "DATA/10_AREA.G/G_DATA.BIN" },
    .{ .letter = 'h', .id = "world_h", .path = "DATA/11_AREA.H/H_DATA.BIN" },
    .{ .letter = 'z', .id = "world_z", .path = "DATA/15_AREA.Z/Z_DATA.BIN" },
};

const LocalMapEntry = struct { local: u8, id: []const u8 };

const EncounterBatchSpec = struct {
    area_path: []const u8,
    dir_off: usize,
    bf_id: []const u8,
    id_prefix: []const u8,
    local_map: []const LocalMapEntry,
    extra_idx: ?usize = null,
    extra_title: ?[]const u8 = null,
    extra_no_reward: bool = false,
    extra_finish: ?ScriptedFinish = null,
};

const vb1_map = [_]LocalMapEntry{ .{ .local = 1, .id = "vb1_soldier_1" }, .{ .local = 2, .id = "vb1_soldier_2" } };
const va3_map = [_]LocalMapEntry{ .{ .local = 1, .id = "va3_soldier_1" }, .{ .local = 2, .id = "va3_soldier_2" }, .{ .local = 3, .id = "va3_soldier_3" } };
const va8_map = [_]LocalMapEntry{ .{ .local = 1, .id = "va8_slasher_rabbit" }, .{ .local = 2, .id = "va8_giant_snail" }, .{ .local = 3, .id = "va8_killer_slime" } };
const va2_map = [_]LocalMapEntry{ .{ .local = 1, .id = "empire_soldier_1" }, .{ .local = 2, .id = "empire_soldier_2" }, .{ .local = 3, .id = "empire_soldier_3" }, .{ .local = 4, .id = "va2_captain" } };
const va4_map1 = [_]LocalMapEntry{ .{ .local = 1, .id = "va4_holly_boy" }, .{ .local = 2, .id = "va4_furfur" } };
const va4_map2 = [_]LocalMapEntry{.{ .local = 1, .id = "va4_golem" }};
const va7_map1 = [_]LocalMapEntry{ .{ .local = 1, .id = "va7_soldier_ant" }, .{ .local = 2, .id = "va7_bandit_lv5a" }, .{ .local = 3, .id = "va7_bandit_lv7" }, .{ .local = 4, .id = "va7_bandit_lv5b" }, .{ .local = 5, .id = "va7_black_wild_boar" } };
const va7_map2 = [_]LocalMapEntry{ .{ .local = 1, .id = "va7_queen_ant" }, .{ .local = 2, .id = "va7_soldier_ant" } };
const va7_map3 = [_]LocalMapEntry{.{ .local = 1, .id = "va7_queen_ant" }};
const va7_map4 = [_]LocalMapEntry{ .{ .local = 5, .id = "va7_bandit_lv5a" }, .{ .local = 6, .id = "va7_bandit_lv7" }, .{ .local = 7, .id = "va7_bandit_lv5b" } };
const va7_map5 = [_]LocalMapEntry{ .{ .local = 3, .id = "va7_varkas" }, .{ .local = 4, .id = "va7_sydonia" } };
const vb6_map = [_]LocalMapEntry{ .{ .local = 1, .id = "kobold_type_1" }, .{ .local = 2, .id = "kobold_type_2" }, .{ .local = 3, .id = "vb6_holly_spirit" }, .{ .local = 4, .id = "vb6_holly_boy" } };
const vb3_map = [_]LocalMapEntry{ .{ .local = 1, .id = "vb3_robot_soldier_1" }, .{ .local = 2, .id = "vb3_robot_soldier_2" } };

const route_encounter_batches = [_]EncounterBatchSpec{
    .{ .area_path = "DATA/02_AREA.B/VB1.BIN", .dir_off = 0x3A2F8, .bf_id = "vb1_school", .id_prefix = "vb1_school", .local_map = &vb1_map },
    .{ .area_path = "DATA/01_AREA.A/VA3.BIN", .dir_off = 0x51EF8, .bf_id = "va3_raid", .id_prefix = "va3_raid", .local_map = &va3_map },
    .{ .area_path = "DATA/01_AREA.A/VA8.BIN", .dir_off = 0x2A8DC, .bf_id = "va8_ord", .id_prefix = "va8_ord_", .local_map = &va8_map },
    .{ .area_path = "DATA/01_AREA.A/VA2.BIN", .dir_off = 0x405B0, .bf_id = "va2_rescue", .id_prefix = "va2_rescue_pair", .local_map = &va2_map },
    .{ .area_path = "DATA/01_AREA.A/VA2.BIN", .dir_off = 0x405E8, .bf_id = "va2_rescue", .id_prefix = "va2_rescue_squad", .local_map = &va2_map },
    .{ .area_path = "DATA/01_AREA.A/VA4.BIN", .dir_off = 0x5B5A8, .bf_id = "va4_ord", .id_prefix = "va4_ord_", .local_map = &va4_map1 },
    .{ .area_path = "DATA/01_AREA.A/VA4.BIN", .dir_off = 0x67554, .bf_id = "va4_ord", .id_prefix = "va4_golem", .local_map = &va4_map2, .extra_idx = 1, .extra_title = "Golem" },
    .{ .area_path = "DATA/01_AREA.A/VA7.BIN", .dir_off = 0x3422C, .bf_id = "va7_ord1", .id_prefix = "va7_ord_r0_", .local_map = &va7_map1 },
    .{ .area_path = "DATA/01_AREA.A/VA7.BIN", .dir_off = 0x34248, .bf_id = "va7_ord2", .id_prefix = "va7_ord_", .local_map = &va7_map1 },
    .{ .area_path = "DATA/01_AREA.A/VA7.BIN", .dir_off = 0x5BDF8, .bf_id = "va7_r9", .id_prefix = "va7_r9_b0", .local_map = &va7_map2, .extra_idx = 1, .extra_title = "Queen Ant", .extra_no_reward = true, .extra_finish = .{ .after_round = 2, .wait_ticks = 12 } },
    .{ .area_path = "DATA/01_AREA.A/VA7.BIN", .dir_off = 0x5BE14, .bf_id = "va7_r9", .id_prefix = "va7_r9_b1", .local_map = &va7_map3, .extra_idx = 1, .extra_title = "Queen Ant (Soul Eater)", .extra_no_reward = true, .extra_finish = .{ .after_round = 1, .wait_ticks = 60 } },
    .{ .area_path = "DATA/01_AREA.A/VA7.BIN", .dir_off = 0x5BE4C, .bf_id = "va7_ord1", .id_prefix = "va7_r13_b0", .local_map = &va7_map4, .extra_idx = 1, .extra_title = "Mountain Bandits" },
    .{ .area_path = "DATA/01_AREA.A/VA7.BIN", .dir_off = 0x5BE30, .bf_id = "va7_ord1", .id_prefix = "va7_r13_b1", .local_map = &va7_map5, .extra_idx = 1, .extra_title = "Varkas & Sydonia" },
    .{ .area_path = "DATA/02_AREA.B/VB6.BIN", .dir_off = 0x63D1C, .bf_id = "vb6_ord", .id_prefix = "vb6_ord_", .local_map = &vb6_map },
    .{ .area_path = "DATA/02_AREA.B/VB3.BIN", .dir_off = 0x67DC0, .bf_id = "vb3_wheel", .id_prefix = "vb3_wheel_monster", .local_map = &vb3_map },
};

const EnemyOpts = struct {
    include_foot: bool = false,
    force_single_idle: bool = false,
    include_identified: bool = true,
    include_drops: bool = true,
    extra_knockout_from_table: bool = false,
    effect_offset_from_rec: bool = false,
    u8_magic_luck: bool = false,
    axis_aligned: bool = false,
    trim_name: bool = true,
};

fn buildRegularEnemy(
    arena: std.mem.Allocator,
    raw: []const u8,
    base: u32,
    rec_off: usize,
    stable_id: []const u8,
    target_policy: TargetPolicy,
    action_policy: ActionPolicy,
    anim_indices: ?[]const usize,
    drop_table: *const [256]?DropTableEntry,
    atlas: *battle_art.SpriteAtlas,
    opts: EnemyOpts,
) !EnemyProfile {
    const raw_rec = raw[rec_off .. rec_off + 64];
    const name = if (opts.trim_name) try decodeTextTrim(arena, raw_rec, 16) else try decodeTextRaw(arena, raw_rec, 16);
    const lvl = raw_rec[16];
    const max_hp = readU16(raw_rec, 18);
    const atk = readU16(raw_rec, 20);
    const skl = readU16(raw_rec, 22);
    const defn = readU16(raw_rec, 24);
    const spd = readU16(raw_rec, 26);
    const mgc: u16 = if (opts.u8_magic_luck) raw_rec[28] else readU16(raw_rec, 28);
    const lck: u16 = if (opts.u8_magic_luck) raw_rec[29] else readU16(raw_rec, 30);
    const flags = readU16(raw_rec, 38);
    const atab_off: usize = @intCast(readU32(raw_rec, 40) - base);
    const sec_off: usize = @intCast(readU32(raw_rec, 44) - base);
    const money = decodeMoney(raw_rec);

    var art = try battle_art.decodeEnemyArtOpts(arena, raw, sec_off, atab_off, base, anim_indices, opts.axis_aligned);
    defer art.deinit(arena);

    const packed_poses = try arena.alloc(?battle_art.PackedPose, art.poses.len);
    for (art.poses, packed_poses) |maybe_pose, *dst| {
        dst.* = if (maybe_pose) |p| try atlas.packPose(p) else null;
    }

    const idle_idx = art.animations[0][0].pose;
    const idle_packed = packed_poses[idle_idx].?;
    const foot_y: ?i32 = if (opts.include_foot) try battle_art.footOffsetY(art.poses[idle_idx].?) else null;

    var attack_frames: []TimedPoseFrame = &.{};
    var motion: ?battle_art.Motion = null;
    if (opts.force_single_idle) {
        const one = try arena.alloc(TimedPoseFrame, 1);
        one[0] = .{ .pose = idle_packed, .ticks = 1, .source_pose = idle_idx };
        attack_frames = one;
    } else if (action_policy == .attack) {
        const res = try battle_art.extractRouteEnemyAttack(arena, raw, atab_off, base, art.animations, packed_poses, anim_indices);
        attack_frames = try toFrames(arena, res.frames);
        motion = res.motion;
    }

    return .{
        .id = stable_id,
        .name = name,
        .max_hp = max_hp,
        .level = lvl,
        .money = money,
        .stats = .{ .attack = atk, .defense = defn, .skill = skl, .speed = spd, .magic = mgc, .luck = lck },
        .sprite = idle_packed,
        .foot_offset_y = foot_y,
        .attack = attack_frames,
        .motion = motion,
        .affinities = buildAffinities(raw_rec),
        .fire_affinity = affinity_names[raw_rec[32]],
        .other_affinity = affinity_names[raw_rec[37]],
        .death_immune = (flags & 0x4000) != 0,
        .airborne = (flags & 32) != 0,
        .target_policy = target_policy,
        .action_policy = action_policy,
        .dodges_attacks = if (action_policy == .attack) false else (flags & 4) != 0,
        .unavoidable_attack = if (action_policy == .attack) false else (flags & 8) != 0,
        .drops = if (opts.include_drops) try buildDrops(raw_rec, drop_table, opts.include_identified) else null,
        .knockout_ticks = if (opts.extra_knockout_from_table) try battle_art.squirrelKnockoutTicks(arena, raw, atab_off) else null,
        .effect_offset = if (opts.effect_offset_from_rec) .{ readI16(raw_rec, 60), readI16(raw_rec, 62) } else null,
    };
}

pub fn compileToDir(
    io: std.Io,
    gpa: std.mem.Allocator,
    image: *disc.Image,
    catalog_bytes: []const u8,
    pose_families_bytes: []const u8,
    catalogue_json_bytes: []const u8,
    magic_catalogue_bytes: []const u8,
    out_dir_path: []const u8,
) !void {
    return compileBattleToDir(io, gpa, image, catalog_bytes, pose_families_bytes, catalogue_json_bytes, magic_catalogue_bytes, out_dir_path, false);
}

pub fn compileFullToDir(
    io: std.Io,
    gpa: std.mem.Allocator,
    image: *disc.Image,
    catalog_bytes: []const u8,
    pose_families_bytes: []const u8,
    catalogue_json_bytes: []const u8,
    magic_catalogue_bytes: []const u8,
    out_dir_path: []const u8,
) !void {
    return compileBattleToDir(io, gpa, image, catalog_bytes, pose_families_bytes, catalogue_json_bytes, magic_catalogue_bytes, out_dir_path, true);
}

fn compileBattleToDir(
    io: std.Io,
    gpa: std.mem.Allocator,
    image: *disc.Image,
    catalog_bytes: []const u8,
    pose_families_bytes: []const u8,
    catalogue_json_bytes: []const u8,
    magic_catalogue_bytes: []const u8,
    out_dir_path: []const u8,
    full: bool,
) !void {
    if (std.mem.indexOf(u8, out_dir_path, "kit/work/accepted") != null or
        std.mem.indexOf(u8, out_dir_path, "assets_zig") != null)
    {
        return error.RefusedStagingWrite;
    }

    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();

    const entries = try catalog.parseCatalog(arena, catalog_bytes);
    const parsed_cat = try std.json.parseFromSlice([]const std.json.Value, arena, catalog_bytes, .{});
    const slus = try catalog.loadSlus(io, arena, image, entries);
    const main = try catalog.loadMain(io, arena, image, entries);

    const tables = try item_tables.compileFromMainBody(arena, main.body);
    const play_resources = try catalog.loadPlayResources(io, arena, image, entries);
    const char_out = try characters.compileFromImages(arena, slus, main.body, play_resources);
    const prep_data = try preparation.compile(arena, main.body, char_out.templates, tables, play_resources);
    const magic_out = try magic.compile(arena, main, tables, prep_data.runes, magic_catalogue_bytes);

    var files = DiscFileCache.init(io, gpa, image, entries);
    defer files.deinit();

    // Parse pose_families.json (attack bindings for late 25 characters)
    var pf_attack_map = std.StringHashMap([]const usize).init(arena);
    {
        const pf_parsed = try std.json.parseFromSlice(std.json.Value, arena, pose_families_bytes, .{});
        const actors_arr = pf_parsed.value.object.get("actors").?.array.items;
        for (actors_arr) |actor_val| {
            const actor_obj = actor_val.object;
            const id = actor_obj.get("id").?.string;
            const bindings = actor_obj.get("bindings").?.array.items;
            for (bindings) |b_val| {
                const b_obj = b_val.object;
                if (std.mem.eql(u8, b_obj.get("family").?.string, "attack") and
                    std.mem.eql(u8, b_obj.get("state").?.string, "supported"))
                {
                    const anims_arr = b_obj.get("animations").?.array.items;
                    const anims = try arena.alloc(usize, anims_arr.len);
                    for (anims_arr, anims) |av, *dst| dst.* = @intCast(av.integer);
                    try pf_attack_map.put(id, anims);
                    break;
                }
            }
        }
    }

    // Parse the party catalogue (exact late 25 character order + initial
    // inventory/rune seeds) from ZON, falling back to the legacy JSON form.
    const CatSeed = struct {
        id: []const u8,
        name: []const u8,
        source_cid: u32,
        resource: []const u8,
        growth: [6]u16,
        hp_max: u16,
        level: u8,
        stats: [6]u16,
        rune_locked: bool,
        rune_name: ?[]const u8,
        equipped_ids: []const []const u8,
    };
    var cat_seeds: std.ArrayList(CatSeed) = .empty;
    var cat_by_id = std.StringHashMap(CatSeed).init(arena);
    {
        const catalogue = try parseCatalogue(arena, catalogue_json_bytes);
        for (catalogue.characters) |ch| {
            var eq_ids: std.ArrayList([]const u8) = .empty;
            for (ch.seed.inventory) |entry| {
                if (entry.slot != null) try eq_ids.append(arena, entry.id);
            }
            const item: CatSeed = .{
                .id = ch.id,
                .name = ch.name,
                .source_cid = ch.source_character_id,
                .resource = ch.resource,
                .growth = ch.growth,
                .hp_max = ch.seed.max_hp,
                .level = ch.seed.level,
                .stats = ch.seed.stats,
                .rune_locked = ch.seed.rune_locked,
                .rune_name = ch.seed.rune_name,
                .equipped_ids = try eq_ids.toOwnedSlice(arena),
            };
            try cat_seeds.append(arena, item);
            try cat_by_id.put(ch.id, item);
        }
    }

    // Lookup maps for source character templates & weapons
    var tpl_by_id = std.StringHashMap(char_content.SourceTemplate).init(arena);
    for (char_out.templates.templates) |tpl| {
        const sid = try items.stableId(arena, tpl.name.?);
        try tpl_by_id.put(sid, tpl);
    }
    var wpn_by_id = std.StringHashMap(prep_content.CharacterWeapon).init(arena);
    for (prep_data.weapons) |w| try wpn_by_id.put(w.stable_id, w);

    // Ordered 53 early + 25 late party IDs
    var early_ids: std.ArrayList([]const u8) = .empty;
    var early_set = std.StringHashMap(void).init(arena);
    for (initial_six) |h| {
        try early_ids.append(arena, h.id);
        try early_set.put(h.id, {});
    }
    try early_ids.append(arena, "maas");
    try early_set.put("maas", {});
    for (mid_party_order) |id| {
        try early_ids.append(arena, id);
        try early_set.put(id, {});
    }
    for (unite_alpha_tail) |id| {
        try early_ids.append(arena, id);
        try early_set.put(id, {});
    }

    var late_infos: std.ArrayList(battle_systems.LateMemberInfo) = .empty;
    var late_seeds: std.ArrayList(CatSeed) = .empty;
    var late_ids: std.ArrayList([]const u8) = .empty;
    for (cat_seeds.items) |cs| {
        const is_late = !early_set.contains(cs.id);
        if (is_late) {
            try late_seeds.append(arena, cs);
            try late_ids.append(arena, cs.id);
        }
        try late_infos.append(arena, .{
            .id = cs.id,
            .rune_name = cs.rune_name,
            .equipped_ids = cs.equipped_ids,
            .is_late = is_late,
        });
    }

    // Systems, Protection, RoundStart
    var systems = try battle_systems.buildSystems(
        arena,
        main.body,
        slus.body,
        tables,
        magic_out,
        prep_data,
        early_ids.items,
        late_infos.items,
    );
    const b_data_init = try files.get("DATA/02_AREA.B/B_DATA.BIN");
    const protection = try battle_systems.buildProtection(arena, main.body, b_data_init, char_out.templates.templates, play_resources);
    const round_start = try battle_systems.buildRoundStart(main.body);

    // Build rune_id -> slug lookup from systems.runes + table
    var rune_slug_by_name = std.StringHashMap([]const u8).init(arena);
    for (systems.runes) |sr| try rune_slug_by_name.put(sr.name, sr.id);

    // Sprite Atlas (4096x4096 max; temp 4096x8192 when full-repacking) with SHA-256 dedup
    var actor_atlas = try battle_art.SpriteAtlas.init(gpa, 4096, if (full) 8192 else 4096);
    defer actor_atlas.deinit();

    // 1. Build 78 Party Profiles + Medicine Timings
    var party_list: std.ArrayList(PartyProfile) = .empty;
    var medicine_list: std.ArrayList(battle_systems.MedicineTiming) = .empty;

    const makeWeapon = struct {
        fn restoreEscapes(alloc: std.mem.Allocator, s: []const u8) ![]const u8 {
            var cur = s;
            if (std.mem.indexOf(u8, cur, "\u{e05b}") != null) {
                cur = try std.mem.replaceOwned(u8, alloc, cur, "\u{e05b}", "\\x5b");
            }
            if (std.mem.indexOf(u8, cur, "\u{e054}") != null) {
                cur = try std.mem.replaceOwned(u8, alloc, cur, "\u{e054}", "&");
            }
            return cur;
        }

        fn get(alloc: std.mem.Allocator, w: prep_content.CharacterWeapon) !WeaponInfo {
            var names: [16][]const u8 = undefined;
            for (w.names, 0..) |nm, ni| {
                names[ni] = try restoreEscapes(alloc, nm);
            }
            return .{
                .initial_level = w.initial_level,
                .names = names,
                .powers = w.powers,
                .upgrade_costs = w.upgrade_costs,
                .element = if (w.element != .none) std.meta.stringToEnum(Element, @tagName(w.element)).? else null,
            };
        }
    }.get;

    // Shared cast script selected animation indices (avoids broken unused F-records)
    const cast_ops = try battle_art.scriptAt(arena, main.body, 0x8016C194 - battle_systems.main_base);

    for (early_ids.items, 0..) |id, idx| {
        var scratch = std.heap.ArenaAllocator.init(gpa);
        defer scratch.deinit();
        const sa = scratch.allocator();

        const tpl = tpl_by_id.get(id).?;
        const wpn = wpn_by_id.get(id).?;
        const play_path = try std.fmt.allocPrint(sa, "DATA/04_PLAY/{s}", .{tpl.sprite_file.?});
        const raw = try files.get(play_path);
        const play_sec = readU32(raw, 36);

        const is_ranged_empty = containsStr(&ranged_empty_attack_ids, id);
        const axis_aligned_atk = std.mem.eql(u8, id, "humphrey") or std.mem.eql(u8, id, "sonya");

        const table = readU32(raw, 32);
        var full_sel: std.ArrayList(usize) = .empty;
        try full_sel.append(sa, 0);
        if (!is_ranged_empty) {
            for ([2]usize{ 1, 4 }) |slot| {
                const ops = try battle_art.scriptAt(sa, raw, readU32(raw, table + slot * 4));
                for (ops) |op| {
                    if (op.op == 4 and op.args[0] >= 0) {
                        const aidx: usize = @intCast(op.args[0]);
                        if (std.mem.indexOfScalar(usize, full_sel.items, aidx) == null) {
                            try full_sel.append(sa, aidx);
                        }
                    }
                }
            }
        }
        for (cast_ops) |op| {
            if (op.op == 4 and op.args[0] >= 0) {
                const aidx: usize = @intCast(op.args[0]);
                if (std.mem.indexOfScalar(usize, full_sel.items, aidx) == null) {
                    try full_sel.append(sa, aidx);
                }
            }
        }

        var full_art = try battle_art.decodeSectionArt(sa, raw, play_sec, 0, .{
            .animation_indices = full_sel.items,
            .selected_poses_only = true,
            .axis_aligned_packet = axis_aligned_atk,
        });
        defer full_art.deinit(sa);

        const idle_pose_idx = full_art.animations[0][0].pose;
        const sprite = try actor_atlas.packPose(full_art.poses[idle_pose_idx].?);
        const foot_y = try battle_art.footOffsetY(full_art.poses[idle_pose_idx].?);

        var atk_frames: []TimedPoseFrame = &.{};
        var motion: ?battle_art.Motion = null;
        if (!is_ranged_empty) {
            const sched = try battle_art.partyAttackSchedule(sa, raw, full_art.poses, full_art.animations, &actor_atlas);
            atk_frames = try toFrames(arena, sched.frames);
            motion = sched.motion;
        }

        const cast_res = try battle_art.castTrack(sa, main.body, battle_systems.main_base, full_art.poses, full_art.animations, &actor_atlas);
        const cast_frames = try toFrames(arena, cast_res.frames);

        const named = try battle_art.decodePlayNamedArts(arena, raw, &actor_atlas);
        try medicine_list.append(arena, try battle_systems.computeMedicineTiming(sa, id, raw));

        var max_hp = tpl.hp_max;
        var level = tpl.level;
        var stats: PartyStats = .{
            .attack = @as(u16, tpl.stats[0]) + wpn.powers[wpn.initial_level - 1],
            .defense = tpl.stats[2],
            .skill = tpl.stats[1],
            .speed = tpl.stats[3],
            .magic = tpl.stats[4],
            .luck = tpl.stats[5],
        };
        var rune_id: ?[]const u8 = if (tpl.rune_id != 0)
            if (tables.tables.rune_names[tpl.rune_id - 1]) |rn| rune_slug_by_name.get(rn) else null
        else
            null;
        if (idx < initial_six.len) {
            const h = initial_six[idx];
            max_hp = h.hp;
            level = 5;
            stats = .{
                .attack = h.atk,
                .defense = h.def,
                .skill = h.skl,
                .speed = h.spd,
                .magic = h.mgc,
                .luck = 20,
            };
            rune_id = h.rune;
        }

        var growth_u16: [6]u16 = undefined;
        for (tpl.growth, 0..) |g, gk| growth_u16[gk] = g;

        try party_list.append(arena, .{
            .id = id,
            .name = tpl.name.?,
            .max_hp = max_hp,
            .level = level,
            .growth = growth_u16,
            .stats = stats,
            .sprite = sprite,
            .foot_offset_y = foot_y,
            .attack = atk_frames,
            .motion = motion,
            .rune = rune_id,
            .weapon_range = std.meta.stringToEnum(WeaponRange, @tagName(wpn.range_name)).?,
            .cast = cast_frames,
            .cast_impact = cast_res.impact,
            .revival_art = named.revival,
            .item_art = named.item,
            .rune_locked = tpl.rune_locked != 0,
            .weapon = try makeWeapon(arena, wpn),
        });
    }

    // Late 25 members (`export_opening_profiles.py`)
    for (late_seeds.items) |cs| {
        var scratch = std.heap.ArenaAllocator.init(gpa);
        defer scratch.deinit();
        const sa = scratch.allocator();

        const wpn = wpn_by_id.get(cs.id).?;
        const play_path = try std.fmt.allocPrint(sa, "DATA/04_PLAY/{s}", .{cs.resource});
        const raw = try files.get(play_path);
        const play_sec = readU32(raw, 36);

        // `export_battle_sprite_sections.py` uses axis-aligned fallback if inclusive leaves page
        const bs = try battle_sections.decodePlay(sa, raw);
        const sprite_pose = bs.poses[0];
        const sp_img = try area_art.RgbaImage.init(sa, sprite_pose.width, sprite_pose.height, .{ 0, 0, 0, 0 });
        @memcpy(std.mem.sliceAsBytes(sp_img.pixels), sprite_pose.rgba);
        const sprite = try actor_atlas.packPose(.{ .image = sp_img, .anchor_x = sprite_pose.anchor_x, .anchor_y = sprite_pose.anchor_y });

        var pose_cache = std.AutoHashMap(usize, battle_art.PackedPose).init(sa);
        try pose_cache.put(0, sprite);

        var anim_indices: []const usize = undefined;
        if (pf_attack_map.get(cs.id)) |pf| {
            anim_indices = pf;
        } else {
            var derived: std.ArrayList(usize) = .empty;
            const table = readU32(raw, 32);
            for ([2]usize{ 1, 4 }) |slot| {
                const cursor = readU32(raw, table + slot * 4);
                const ops = try battle_art.scriptAt(sa, raw, cursor);
                for (ops) |op| {
                    if (op.op == 4 and op.args[0] >= 0) {
                        const aidx: usize = @intCast(op.args[0]);
                        if (bs.animations[aidx].pairs.len > 0 and std.mem.indexOfScalar(usize, derived.items, aidx) == null) {
                            try derived.append(sa, aidx);
                        }
                    }
                }
            }
            anim_indices = derived.items;
        }

        var atk_frames: std.ArrayList(TimedPoseFrame) = .empty;
        var total_ticks: u32 = 0;
        for (anim_indices) |aidx| {
            for (bs.animations[aidx].pairs) |pair| {
                const p_idx: usize = pair.pose;
                const gop = try pose_cache.getOrPut(p_idx);
                if (!gop.found_existing) {
                    const bp_pose = bs.poses[p_idx];
                    const img = try area_art.RgbaImage.init(sa, bp_pose.width, bp_pose.height, .{ 0, 0, 0, 0 });
                    @memcpy(std.mem.sliceAsBytes(img.pixels), bp_pose.rgba);
                    gop.value_ptr.* = try actor_atlas.packPose(.{ .image = img, .anchor_x = bp_pose.anchor_x, .anchor_y = bp_pose.anchor_y });
                }
                const t: u16 = if (pair.ticks == 0) 256 else pair.ticks;
                total_ticks += t;
                try atk_frames.append(arena, .{ .pose = gop.value_ptr.*, .ticks = t, .source_pose = null });
            }
        }
        const dur = @max(@as(u32, 4), total_ticks);
        const proto_motion: battle_art.Motion = .{
            .approach_start = 0,
            .approach = .{ .ticks = 2, .acceleration_step = 0, .offset = .{ .x = 0, .y = 0, .z = 0 }, .velocity = .{ .x = 0, .y = 0, .z = 0 } },
            .impact_tick = 2,
            .ready_tick = 2,
            .return_start = dur - 2,
            .retreat = .{ .ticks = 2, .acceleration_step = 0, .offset = .{ .x = 0, .y = 0, .z = 0 }, .velocity = .{ .x = 0, .y = 0, .z = 0 } },
            .duration = dur,
        };

        const named = try battle_art.decodePlayNamedArts(arena, raw, &actor_atlas);
        try medicine_list.append(arena, try battle_systems.computeMedicineTiming(sa, cs.id, raw));
        _ = play_sec;

        const rune_id: ?[]const u8 = if (std.mem.eql(u8, cs.id, "ted"))
            "masked_rune_32"
        else if (cs.rune_name) |rn|
            rune_slug_by_name.get(rn)
        else
            null;

        try party_list.append(arena, .{
            .id = cs.id,
            .name = cs.name,
            .max_hp = cs.hp_max,
            .level = cs.level,
            .growth = cs.growth,
            .stats = .{
                .attack = cs.stats[0] + wpn.powers[wpn.initial_level - 1],
                .skill = cs.stats[1],
                .defense = cs.stats[2],
                .speed = cs.stats[3],
                .magic = cs.stats[4],
                .luck = cs.stats[5],
            },
            .sprite = sprite,
            .foot_offset_y = 0,
            .attack = try atk_frames.toOwnedSlice(arena),
            .motion = proto_motion,
            .rune = rune_id,
            .weapon_range = std.meta.stringToEnum(WeaponRange, @tagName(wpn.range_name)).?,
            .revival_art = named.revival,
            .item_art = named.item,
            .rune_locked = cs.rune_locked,
            .weapon = try makeWeapon(arena, wpn),
        });
    }

    // 2. Output dir + floor.png + world_a ground + ground.png strips
    var out_dir = try std.Io.Dir.cwd().createDirPathOpen(io, out_dir_path, .{});
    defer out_dir.close(io);

    const drop_table = try buildDropTable(arena, tables);
    const a_data = try files.get("DATA/01_AREA.A/A_DATA.BIN");
    const a_dir = try battle_ground.areaDirectory(a_data, area_base);
    const world_a_g = try battle_ground.buildWorldAGround(arena, a_data, a_dir.directory, area_base);
    const floor_img = try battle_ground.renderFloor(arena, world_a_g.image, world_a_g.mesh, main.body, battle_ground.proj_h_base * 0.576, 24.0, 38.0);
    {
        const floor_png = try png.encode(gpa, floor_img.width, floor_img.height, floor_img.pixels);
        defer gpa.free(floor_png);
        try out_dir.writeFile(io, .{ .sub_path = "floor.png", .data = floor_png });
    }

    // World A top scenery[20]
    const wa_scenery_info = try battle_ground.directoryScenery(arena, a_data, a_dir.directory, area_base);
    var wa_sc_art = try battle_art.decodeSectionArt(arena, a_data, wa_scenery_info.section, area_base, .{});
    defer wa_sc_art.deinit(arena);
    var wa_sc_packed: [64]battle_art.PackedPose = undefined;
    for (wa_sc_art.poses, 0..) |mp, pi| wa_sc_packed[pi] = try actor_atlas.packPose(mp.?);
    const wa_scenery = try arena.alloc(SceneryEntry, wa_scenery_info.placements.len);
    for (wa_scenery_info.placements, wa_scenery) |pl, *dst| {
        const pose_idx = wa_sc_art.animations[@intCast(pl.descriptor)][0].pose;
        dst.* = .{ .sprite = wa_sc_packed[pose_idx], .position = pl.world };
    }

    // 3. Build Enemies (0..133) + Encounters + Battlefields (world_a..vzv)
    var enemies_list: std.ArrayList(EnemyProfile) = .empty;
    var enemy_by_id = std.StringHashMap(EnemyProfile).init(arena);
    var encounters_list: std.ArrayList(Encounter) = .empty;
    var seen_enc_ids = std.StringHashMap(void).init(arena);
    var bf_list: std.ArrayList(Battlefield) = .empty;
    var seen_bfs = std.StringHashMap(void).init(arena);

    const recordEnemy = struct {
        fn add(alloc: std.mem.Allocator, list: *std.ArrayList(EnemyProfile), map: *std.StringHashMap(EnemyProfile), prof: EnemyProfile) !void {
            try list.append(alloc, prof);
            try map.put(prof.id, prof);
        }
    }.add;

    // 3a. Area A initial 5: bonbon, wild_boar, crow, red_soldier_ant, mosquito
    const a_enemy_table = a_dir.enemy_table;
    for ([5]struct { lid: u8, id: []const u8, tpol: TargetPolicy, apol: ActionPolicy }{
        .{ .lid = 1, .id = "bonbon", .tpol = .front_first, .apol = .source_melee },
        .{ .lid = 4, .id = "wild_boar", .tpol = .front_first, .apol = .source_melee },
        .{ .lid = 3, .id = "crow", .tpol = .any_row, .apol = .source_melee },
        .{ .lid = 5, .id = "red_soldier_ant", .tpol = .front_first, .apol = .ant_double_strike },
        .{ .lid = 2, .id = "mosquito", .tpol = .front_first, .apol = .source_melee },
    }) |spec| {
        const rec_off = try battle_ground.ptr(a_data, a_enemy_table + 4 * @as(usize, spec.lid), area_base);
        var prof = try buildRegularEnemy(
            arena,
            a_data,
            area_base,
            rec_off,
            spec.id,
            spec.tpol,
            spec.apol,
            null,
            &drop_table,
            &actor_atlas,
            .{
                .force_single_idle = std.mem.eql(u8, spec.id, "bonbon"),
                .trim_name = false,
            },
        );
        if (std.mem.eql(u8, spec.id, "bonbon")) {
            prof.motion = try battle_art.bonbonMotion(arena, a_data, rec_off, area_base);
            const bonbon_atk = try arena.alloc(TimedPoseFrame, 1);
            bonbon_atk[0] = .{
                .pose = prof.sprite,
                .ticks = @intCast(prof.motion.?.duration),
                .source_pose = null,
            };
            prof.attack = bonbon_atk;
        }
        try recordEnemy(arena, &enemies_list, &enemy_by_id, prof);
    }

    // 3b. LATER_ENEMIES (indices 5..14)
    const later_enemies = [_]struct { reg: u8, path: []const u8, lid: u8, id: []const u8 }{
        .{ .reg = 'b', .path = "DATA/02_AREA.B/B_DATA.BIN", .lid = 2, .id = "flying_squirrel" },
        .{ .reg = 'b', .path = "DATA/02_AREA.B/B_DATA.BIN", .lid = 4, .id = "roc" },
        .{ .reg = 'd', .path = "DATA/07_AREA.D/D_DATA.BIN", .lid = 2, .id = "mad_ivy" },
        .{ .reg = 'e', .path = "DATA/08_AREA.E/E_DATA.BIN", .lid = 3, .id = "hell_hound" },
        .{ .reg = 'e', .path = "DATA/08_AREA.E/E_DATA.BIN", .lid = 4, .id = "grave_master" },
        .{ .reg = 'f', .path = "DATA/09_AREA.F/F_DATA.BIN", .lid = 1, .id = "ivy" },
        .{ .reg = 'g', .path = "DATA/10_AREA.G/G_DATA.BIN", .lid = 2, .id = "grizzly_bear" },
        .{ .reg = 'h', .path = "DATA/11_AREA.H/H_DATA.BIN", .lid = 1, .id = "rabbit_bird" },
        .{ .reg = 'z', .path = "DATA/15_AREA.Z/Z_DATA.BIN", .lid = 2, .id = "simurgh" },
        .{ .reg = 'z', .path = "DATA/15_AREA.Z/Z_DATA.BIN", .lid = 3, .id = "orc" },
    };
    for (later_enemies) |spec| {
        const w_data = try files.get(spec.path);
        const w_dir = try battle_ground.areaDirectory(w_data, area_base);
        const rec_off = try battle_ground.ptr(w_data, w_dir.enemy_table + 4 * @as(usize, spec.lid), area_base);
        const prof = try buildRegularEnemy(
            arena,
            w_data,
            area_base,
            rec_off,
            spec.id,
            .front_first,
            .source_melee,
            null,
            &drop_table,
            &actor_atlas,
            .{ .trim_name = false },
        );
        // LATER_ENEMIES have empty attack in Phase 2A (`action_policy: "source_melee"` -> buildRegularEnemy leaves attack empty!)
        try recordEnemy(arena, &enemies_list, &enemy_by_id, prof);
    }

    // 3c. Area C Kobolds + Strong Arm (15..18)
    const c_data = try files.get("DATA/06_AREA.C/C_DATA.BIN");
    const c_dir = try battle_ground.areaDirectory(c_data, area_base);
    for ([4]struct { lid: u8, id: []const u8, apol: ActionPolicy, has_dodge: bool }{
        .{ .lid = 2, .id = "kobold_type_2", .apol = .source_projectile, .has_dodge = true },
        .{ .lid = 1, .id = "kobold_type_1", .apol = .source_melee, .has_dodge = false },
        .{ .lid = 3, .id = "kobold_type_3", .apol = .source_magic, .has_dodge = false },
        .{ .lid = 4, .id = "strong_arm", .apol = .source_melee, .has_dodge = false },
    }) |spec| {
        const rec_off = try battle_ground.ptr(c_data, c_dir.enemy_table + 4 * @as(usize, spec.lid), area_base);
        var prof = try buildRegularEnemy(
            arena,
            c_data,
            area_base,
            rec_off,
            spec.id,
            .front_first,
            spec.apol,
            null,
            &drop_table,
            &actor_atlas,
            .{
                .force_single_idle = true,
                .include_identified = false,
                .extra_knockout_from_table = true,
                .axis_aligned = true,
                .trim_name = false,
            },
        );
        if (spec.has_dodge) {
            const atab_off: usize = @intCast(readU32(c_data, rec_off + 40) - area_base);
            const dg = try battle_art.enemyDodge(arena, c_data, atab_off);
            prof.dodge = .{
                .animation = dg.animation,
                .back = dg.back,
                .ready_wait = dg.ready_wait,
                .retreat = dg.retreat,
            };
        }
        try recordEnemy(arena, &enemies_list, &enemy_by_id, prof);
    }

    // 3d. Special actor enemies (19..31)
    for ([13]struct { path: []const u8, lid: u8, id: []const u8, tpol: TargetPolicy, apol: ActionPolicy, identified: bool, cmd_null: bool, rab_null: bool, eff_off: bool, axis: bool }{
        .{ .path = "DATA/02_AREA.B/B_DATA.BIN", .lid = 3, .id = "beast_commander", .tpol = .front_first, .apol = .source_commander, .identified = false, .cmd_null = true, .rab_null = false, .eff_off = false, .axis = false },
        .{ .path = "DATA/02_AREA.B/B_DATA.BIN", .lid = 1, .id = "killer_rabbit", .tpol = .front_first, .apol = .source_rabbit, .identified = false, .cmd_null = false, .rab_null = true, .eff_off = true, .axis = true },
        .{ .path = "DATA/15_AREA.Z/Z_DATA.BIN", .lid = 1, .id = "ninja_master", .tpol = .front_first, .apol = .source_ninja, .identified = true, .cmd_null = false, .rab_null = false, .eff_off = true, .axis = true },
        .{ .path = "DATA/10_AREA.G/G_DATA.BIN", .lid = 1, .id = "dagon", .tpol = .front_first, .apol = .source_dagon, .identified = true, .cmd_null = false, .rab_null = false, .eff_off = true, .axis = false },
        .{ .path = "DATA/08_AREA.E/E_DATA.BIN", .lid = 1, .id = "whip_wolf", .tpol = .any_row, .apol = .source_whip_wolf, .identified = true, .cmd_null = false, .rab_null = false, .eff_off = true, .axis = true },
        .{ .path = "DATA/07_AREA.D/D_DATA.BIN", .lid = 1, .id = "holly_fairy", .tpol = .front_first, .apol = .source_holly_fairy, .identified = true, .cmd_null = false, .rab_null = false, .eff_off = true, .axis = true },
        .{ .path = "DATA/08_AREA.E/E_DATA.BIN", .lid = 2, .id = "sorcerer", .tpol = .front_first, .apol = .source_sorcerer, .identified = true, .cmd_null = false, .rab_null = false, .eff_off = true, .axis = false },
        .{ .path = "DATA/10_AREA.G/G_DATA.BIN", .lid = 3, .id = "siren", .tpol = .front_first, .apol = .source_siren, .identified = true, .cmd_null = false, .rab_null = false, .eff_off = true, .axis = true },
        .{ .path = "DATA/11_AREA.H/H_DATA.BIN", .lid = 3, .id = "earth_golem", .tpol = .front_first, .apol = .source_earth_golem, .identified = true, .cmd_null = false, .rab_null = false, .eff_off = true, .axis = true },
        .{ .path = "DATA/07_AREA.D/D_DATA.BIN", .lid = 3, .id = "creeper", .tpol = .front_first, .apol = .source_creeper, .identified = true, .cmd_null = false, .rab_null = false, .eff_off = true, .axis = true },
        .{ .path = "DATA/09_AREA.F/F_DATA.BIN", .lid = 2, .id = "shadow_man", .tpol = .front_first, .apol = .source_shadow_man, .identified = true, .cmd_null = false, .rab_null = false, .eff_off = true, .axis = false },
        .{ .path = "DATA/09_AREA.F/F_DATA.BIN", .lid = 3, .id = "mirage_f", .tpol = .any_row, .apol = .source_mirage_f, .identified = true, .cmd_null = false, .rab_null = false, .eff_off = true, .axis = true },
        .{ .path = "DATA/11_AREA.H/H_DATA.BIN", .lid = 2, .id = "mirage_h", .tpol = .any_row, .apol = .source_mirage_h, .identified = true, .cmd_null = false, .rab_null = false, .eff_off = true, .axis = true },
    }) |spec| {
        const w_data = try files.get(spec.path);
        const w_dir = try battle_ground.areaDirectory(w_data, area_base);
        const rec_off = try battle_ground.ptr(w_data, w_dir.enemy_table + 4 * @as(usize, spec.lid), area_base);
        const prof = try buildRegularEnemy(
            arena,
            w_data,
            area_base,
            rec_off,
            spec.id,
            spec.tpol,
            spec.apol,
            null,
            &drop_table,
            &actor_atlas,
            .{
                .force_single_idle = true,
                .include_identified = spec.identified,
                .extra_knockout_from_table = true,
                .effect_offset_from_rec = spec.eff_off,
                .axis_aligned = spec.axis,
                .trim_name = false,
            },
        );
        try recordEnemy(arena, &enemies_list, &enemy_by_id, prof);
    }

    // 3e. VA2 Imperial Soldiers (32..34)
    const va2_data = try files.get("DATA/01_AREA.A/VA2.BIN");
    const va2_dir_off: usize = @intCast(va2_dir_va - room_base);
    const va2_table = try battle_ground.ptr(va2_data, va2_dir_off + 12, room_base);
    var va2_hurt_sources: [3]battle_spell_assets.HurtEnemySource = undefined;
    for ([3]struct { lid: u8, id: []const u8, tpol: TargetPolicy }{
        .{ .lid = 1, .id = "empire_soldier_1", .tpol = .any_row },
        .{ .lid = 2, .id = "empire_soldier_2", .tpol = .front_first },
        .{ .lid = 3, .id = "empire_soldier_3", .tpol = .front_first },
    }, 0..) |spec, va2_idx| {
        const rec_off = try battle_ground.ptr(va2_data, va2_table + 4 * @as(usize, spec.lid), room_base);
        va2_hurt_sources[va2_idx] = .{
            .id = spec.id,
            .path = "DATA/01_AREA.A/VA2.BIN",
            .base = room_base,
            .rec_off = rec_off,
            .anim_indices = null,
        };
        var prof = try buildRegularEnemy(
            arena,
            va2_data,
            room_base,
            rec_off,
            spec.id,
            spec.tpol,
            .attack,
            null,
            &drop_table,
            &actor_atlas,
            .{
                .include_foot = true,
                .include_identified = false,
                .include_drops = false,
            },
        );
        prof.death_immune = false; // export_va2_battle sets death_immune: False
        try recordEnemy(arena, &enemies_list, &enemy_by_id, prof);
    }

    // 4. Discover disc area directories (`_discover_disc_encounters`)
    const DiscKey = struct { bname: []const u8, dir_off: usize };
    const DiscDirItem = struct { key: DiscKey, path: []const u8 };
    var dir_enc_ids = std.StringHashMap([]const []const u8).init(arena);
    var room_entries: std.ArrayList(struct { id: []const u8, rate: u8, thr: u8, dir_key: []const u8 }) = .empty;

    var dir_paths = std.StringHashMap(DiscDirItem).init(arena);
    var discovered_rooms = try region.discoverAreaRooms(arena, image, io, parsed_cat.value);
    _ = &discovered_rooms;
    for (discovered_rooms) |ref| {
        const slash = std.mem.lastIndexOfScalar(u8, ref.file, '/') orelse 0;
        const bname = if (std.mem.indexOfScalar(u8, ref.file, '/')) |_| ref.file[slash + 1 ..] else ref.file;
        const raw = try files.get(ref.file);
        const rrec = area_art.roomRecord(raw, ref.room) orelse continue;
        const sec_off = area_art.sectionOffset(raw, rrec.section) orelse continue;

        const ents = try region.roomEntities(arena, raw, .{
            .record_off = rrec.record_off,
            .section = rrec.section,
            .entity_off = rrec.entity_off,
            .entity_count = rrec.entity_count,
        });
        for (ents) |ent| {
            const pc = ent.stream_offsets[2] orelse continue;
            const insns = try region.decodeStream(arena, raw, pc, 400);
            for (insns) |in_row| {
                if (in_row.op == 0x47 and in_row.operands.len > 0 and in_row.operands[0] < 0xFE) {
                    if (battle_ground.scriptedDirectory(raw, sec_off, in_row.operands[0], room_base)) |sdir| {
                        if (!(std.mem.eql(u8, bname, "VA2.BIN") and sdir == va2_dir_off) and
                            sdir + 4 <= raw.len)
                        {
                            const w = readU32(raw, sdir);
                            if (w >= room_base and w < room_base + raw.len) {
                                const map_k = try std.fmt.allocPrint(arena, "{s}:0x{x}", .{ bname, sdir });
                                if (!dir_paths.contains(map_k)) {
                                    try dir_paths.put(map_k, .{ .key = .{ .bname = bname, .dir_off = sdir }, .path = ref.file });
                                }
                            }
                        }
                    } else |_| {}
                }
            }
        }
        if (sec_off + 0x3C > raw.len) continue;
        const cfg_ptr = readU32(raw, sec_off + 0x38);
        if (cfg_ptr < room_base or cfg_ptr >= room_base + raw.len - 8) continue;
        const cfg_off: usize = @intCast(cfg_ptr - room_base);
        const rate = raw[cfg_off];
        const thr = raw[cfg_off + 2];
        const dir_ptr = readU32(raw, cfg_off + 4);
        if (dir_ptr < room_base or dir_ptr >= room_base + raw.len) continue;
        const doff: usize = @intCast(dir_ptr - room_base);
        const map_k = try std.fmt.allocPrint(arena, "{s}:0x{x}", .{ bname, doff });
        if (!dir_paths.contains(map_k)) {
            try dir_paths.put(map_k, .{ .key = .{ .bname = bname, .dir_off = doff }, .path = ref.file });
        }
        if (rate > 0) {
            try room_entries.append(arena, .{ .id = ref.id, .rate = rate, .thr = thr, .dir_key = map_k });
        }
    }
    try dir_paths.put("VZV.BIN:0x194d8", .{ .key = .{ .bname = "VZV.BIN", .dir_off = 0x194D8 }, .path = "DATA/15_AREA.Z/VZV.BIN" });

    var spec_enemy_map = std.StringHashMap([]const u8).init(arena);
    for (AreaEnemySpecList.route_specs) |sp| {
        const bn = std.fs.path.basename(sp.area_path);
        const k = try std.fmt.allocPrint(arena, "{s}:0x{x}", .{ bn, sp.rec_va - sp.base });
        try spec_enemy_map.put(k, sp.stable_id);
    }

    var spec_bf_by_ground = std.StringHashMap([]const u8).init(arena);
    for (fixed_battlefields) |bf| {
        const raw = try files.get(bf.area_path);
        const bn = std.fs.path.basename(bf.area_path);
        const g_sec: usize = @intCast(readU32(raw, bf.dir_off) - bf.base);
        const gk = try std.fmt.allocPrint(arena, "{s}:0x{x}", .{ bn, g_sec });
        if (!spec_bf_by_ground.contains(gk)) try spec_bf_by_ground.put(gk, bf.id);
    }

    var route_batch_keys = std.StringHashMap(void).init(arena);
    for (route_encounter_batches) |rb| {
        const bn = std.fs.path.basename(rb.area_path);
        const rk = try std.fmt.allocPrint(arena, "{s}:0x{x}", .{ bn, rb.dir_off });
        try route_batch_keys.put(rk, {});
    }

    // Sort discovered (bname, dir_off) tuples cleanly matching Python
    var sorted_dirs: std.ArrayList(DiscDirItem) = .empty;
    var d_it = dir_paths.valueIterator();
    while (d_it.next()) |v| try sorted_dirs.append(arena, v.*);
    std.mem.sort(DiscDirItem, sorted_dirs.items, {}, struct {
        fn less(_: void, a: DiscDirItem, b: DiscDirItem) bool {
            const c = std.mem.order(u8, a.key.bname, b.key.bname);
            if (c != .eq) return c == .lt;
            return a.key.dir_off < b.key.dir_off;
        }
    }.less);

    var disc_enemies_specs: std.ArrayList(EnemySpec) = .empty;
    var disc_battlefields: std.ArrayList(BattlefieldSpec) = .empty;
    const DiscBatch = struct {
        area_path: []const u8,
        dir_off: usize,
        bf_id: []const u8,
        prefix: []const u8,
        local_map: std.AutoHashMap(u8, []const u8),
    };
    var disc_batches: std.ArrayList(DiscBatch) = .empty;

    for (sorted_dirs.items) |dir_item| {
        const bname = dir_item.key.bname;
        const doff = dir_item.key.dir_off;
        const rk = try std.fmt.allocPrint(arena, "{s}:0x{x}", .{ bname, doff });
        if (route_batch_keys.contains(rk)) continue;

        var scratch = std.heap.ArenaAllocator.init(gpa);
        defer scratch.deinit();
        const sa = scratch.allocator();

        const raw = try files.get(dir_item.path);
        const dot = std.mem.lastIndexOfScalar(u8, bname, '.') orelse bname.len;
        const stem = try std.ascii.allocLowerString(arena, bname[0..dot]);

        const raw_encs = battle_ground.directoryEncounters(sa, raw, doff, room_base) catch continue;
        var st_g = battle_ground.buildStripGround(sa, raw, doff, room_base) catch continue;
        defer st_g.image.deinit(sa);

        var cand_recs: std.ArrayList(struct { rec_off: usize, sid: []const u8 }) = .empty;
        var lmap = std.AutoHashMap(u8, []const u8).init(arena);
        var ok = true;

        for (raw_encs) |enc| {
            for (enc.slots) |slot| {
                const rec_off = slot.stats_offset;
                if (lmap.contains(slot.enemy_id)) continue;
                const ek = try std.fmt.allocPrint(sa, "{s}:0x{x}", .{ bname, rec_off });
                if (spec_enemy_map.get(ek)) |sid| {
                    try lmap.put(slot.enemy_id, sid);
                    continue;
                }
                var existing_sid: ?[]const u8 = null;
                for (cand_recs.items) |cr| if (cr.rec_off == rec_off) {
                    existing_sid = cr.sid;
                    break;
                };
                if (existing_sid) |sid| {
                    try lmap.put(slot.enemy_id, sid);
                    continue;
                }

                if (rec_off + 64 > raw.len) {
                    ok = false;
                    break;
                }
                const raw_rec = raw[rec_off .. rec_off + 64];
                const name = decodeTextTrim(sa, raw_rec, 16) catch {
                    ok = false;
                    break;
                };
                const lvl = raw_rec[16];
                const max_hp = readU16(raw_rec, 18);
                const money = decodeMoney(raw_rec);
                if (name.len == 0 or lvl == 0 or lvl > 99 or max_hp == 0 or max_hp > 32767 or money < 0 or money > 999999) {
                    ok = false;
                    break;
                }
                const atab_off_u32 = readU32(raw_rec, 40);
                const sec_off_u32 = readU32(raw_rec, 44);
                if (atab_off_u32 < room_base or sec_off_u32 < room_base) {
                    ok = false;
                    break;
                }
                const atab_off: usize = @intCast(atab_off_u32 - room_base);
                const sec_off: usize = @intCast(sec_off_u32 - room_base);
                var dart = battle_art.decodeEnemyArt(sa, raw, sec_off, atab_off, room_base, null) catch {
                    ok = false;
                    break;
                };
                defer dart.deinit(sa);
                if (dart.animations.len < 4 or dart.animations[0].len == 0 or dart.animations[1].len == 0 or dart.animations[3].len == 0) {
                    ok = false;
                    break;
                }
                const idle_p = dart.poses[dart.animations[0][0].pose] orelse {
                    ok = false;
                    break;
                };
                _ = battle_art.footOffsetY(idle_p) catch {
                    ok = false;
                    break;
                };

                const dummy_packed = try sa.alloc(?battle_art.PackedPose, dart.poses.len);
                for (dart.poses, dummy_packed) |mp, *dst| {
                    dst.* = if (mp) |p| .{
                        .rect = .{ .x = 0, .y = 0, .w = p.image.width, .h = p.image.height },
                        .anchor_x = p.anchor_x,
                        .anchor_y = p.anchor_y,
                    } else null;
                }
                const atk_chk = battle_art.extractRouteEnemyAttack(sa, raw, atab_off, room_base, dart.animations, dummy_packed, null) catch {
                    ok = false;
                    break;
                };
                if (atk_chk.frames.len == 0) {
                    ok = false;
                    break;
                }

                const slug = try slugify(sa, name);
                const sid = try std.fmt.allocPrint(arena, "{s}_{s}_{x}", .{ stem, slug, rec_off });
                try lmap.put(slot.enemy_id, sid);
                try cand_recs.append(arena, .{ .rec_off = rec_off, .sid = sid });
            }
            if (!ok) break;
        }
        if (!ok) continue;

        const g_sec: usize = @intCast(readU32(raw, doff) - room_base);
        const gk = try std.fmt.allocPrint(arena, "{s}:0x{x}", .{ bname, g_sec });
        const bf_id = spec_bf_by_ground.get(gk) orelse blk: {
            const id = try std.fmt.allocPrint(arena, "{s}_bf_{x}", .{ stem, doff });
            try spec_bf_by_ground.put(gk, id);
            try disc_battlefields.append(arena, .{ .id = id, .area_path = dir_item.path, .dir_off = doff, .base = room_base });
            break :blk id;
        };

        for (cand_recs.items) |cr| {
            const ek = try std.fmt.allocPrint(arena, "{s}:0x{x}", .{ bname, cr.rec_off });
            if (!spec_enemy_map.contains(ek)) {
                try spec_enemy_map.put(ek, cr.sid);
                try disc_enemies_specs.append(arena, .{
                    .area_path = dir_item.path,
                    .base = room_base,
                    .rec_va = room_base + @as(u32, @intCast(cr.rec_off)),
                    .stable_id = cr.sid,
                });
            }
        }

        const prefix = try std.fmt.allocPrint(arena, "{s}_dir_{x}_", .{ stem, doff });
        try disc_batches.append(arena, .{
            .area_path = dir_item.path,
            .dir_off = doff,
            .bf_id = bf_id,
            .prefix = prefix,
            .local_map = lmap,
        });
    }

    // Build all remaining route + discovered enemies (35..133)
    var all_route_specs: std.ArrayList(EnemySpec) = .empty;
    try all_route_specs.appendSlice(arena, &AreaEnemySpecList.route_specs);
    try all_route_specs.appendSlice(arena, disc_enemies_specs.items);

    for (all_route_specs.items) |spec| {
        if (enemy_by_id.contains(spec.stable_id)) continue;
        const raw = try files.get(spec.area_path);
        const rec_off: usize = @intCast(spec.rec_va - spec.base);
        const prof = try buildRegularEnemy(
            arena,
            raw,
            spec.base,
            rec_off,
            spec.stable_id,
            spec.target_policy,
            .attack,
            spec.anim_indices,
            &drop_table,
            &actor_atlas,
            .{
                .include_foot = true,
                .u8_magic_luck = true,
            },
        );
        try recordEnemy(arena, &enemies_list, &enemy_by_id, prof);
    }

    // Build battlefields + ground.png (world_a, va2_s0, then all other 54 battlefields packed at 2048px wide)
    const va2_ground = try battle_ground.buildStripGround(arena, va2_data, va2_dir_off, room_base);
    var ground_strips: std.ArrayList(struct { bf: Battlefield, img: area_art.RgbaImage }) = .empty;

    // 0: va2_s0
    try seen_bfs.put("va2_s0", {});
    try bf_list.append(arena, .{
        .id = "va2_s0",
        .ground = .{ .across = va2_ground.mesh.across, .down = va2_ground.mesh.down, .vertices = va2_ground.mesh.vertices, .tiles = va2_ground.mesh.tiles },
        .ground_atlas = .{ .x = 0, .y = 512, .w = 512, .h = 128 },
        .scenery = &.{},
    });
    // 1: world_a
    try seen_bfs.put("world_a", {});
    try bf_list.append(arena, .{
        .id = "world_a",
        .ground = .{ .across = world_a_g.mesh.across, .down = world_a_g.mesh.down, .vertices = world_a_g.mesh.vertices, .tiles = world_a_g.mesh.tiles },
        .ground_atlas = .{ .x = 0, .y = 0, .w = 512, .h = 512 },
        .scenery = wa_scenery,
    });

    var rem_bf_specs: std.ArrayList(BattlefieldSpec) = .empty;
    try rem_bf_specs.appendSlice(arena, &fixed_battlefields);
    for (world_data_files) |w| {
        if (w.letter == 'a' or w.letter == 'b') continue;
        const raw = try files.get(w.path);
        const wdir = try battle_ground.areaDirectory(raw, area_base);
        try rem_bf_specs.append(arena, .{ .id = w.id, .area_path = w.path, .dir_off = wdir.directory, .base = area_base });
    }
    try rem_bf_specs.appendSlice(arena, disc_battlefields.items);

    for (rem_bf_specs.items) |spec| {
        if (seen_bfs.contains(spec.id)) continue;
        try seen_bfs.put(spec.id, {});
        const raw = try files.get(spec.area_path);
        const sg = try battle_ground.buildStripGround(arena, raw, spec.dir_off, spec.base);

        var bf_scenery: []SceneryEntry = &.{};
        if (spec.has_scenery) {
            const dir_sc = try battle_ground.directoryScenery(arena, raw, spec.dir_off, spec.base);
            var sec_buf: ?[]u8 = null;
            defer if (sec_buf) |b| arena.free(b);
            const sec_data = if (spec.fix_va4) blk: {
                const copy_b = try arena.dupe(u8, raw);
                sec_buf = copy_b;
                std.mem.writeInt(u16, copy_b[dir_sc.section..][0..2], 1, .little);
                break :blk copy_b;
            } else raw;

            var sc_art = try battle_art.decodeSectionArt(arena, sec_data, dir_sc.section, spec.base, .{});
            defer sc_art.deinit(arena);
            const packed_sc = try arena.alloc(battle_art.PackedPose, sc_art.poses.len);
            for (sc_art.poses, packed_sc) |mp, *dst| dst.* = try actor_atlas.packPose(mp.?);
            bf_scenery = try arena.alloc(SceneryEntry, dir_sc.placements.len);
            for (dir_sc.placements, bf_scenery) |pl, *dst| {
                const pose_idx = sc_art.animations[@intCast(pl.descriptor)][0].pose;
                dst.* = .{ .sprite = packed_sc[pose_idx], .position = pl.world };
            }
        }

        const bf_idx = bf_list.items.len;
        try bf_list.append(arena, .{
            .id = spec.id,
            .ground = .{ .across = sg.mesh.across, .down = sg.mesh.down, .vertices = sg.mesh.vertices, .tiles = sg.mesh.tiles },
            .ground_atlas = .{ .x = 0, .y = 0, .w = sg.image.width, .h = sg.image.height },
            .scenery = bf_scenery,
        });
        try ground_strips.append(arena, .{ .bf = bf_list.items[bf_idx], .img = sg.image });
    }

    // Pack ground strips into 2048-wide ground.png matching exact offsets
    {
        const atlas_w: u32 = 2048;
        var gx: u32 = 0;
        var gy: u32 = 640; // (512 + 128) rounded to 32
        var row_h: u32 = 0;
        var bf_slot: usize = 2; // skips va2_s0 (0) and world_a (1)
        for (ground_strips.items) |st| {
            if (gx + st.img.width > atlas_w) {
                gx = 0;
                gy += ((row_h + 31) / 32) * 32;
                row_h = 0;
            }
            bf_list.items[bf_slot].ground_atlas = .{ .x = gx, .y = gy, .w = st.img.width, .h = st.img.height };
            gx += ((st.img.width + 31) / 32) * 32;
            row_h = @max(row_h, st.img.height);
            bf_slot += 1;
        }
        const total_h: u32 = gy + ((row_h + 31) / 32) * 32;
        var merged_ground = try area_art.RgbaImage.init(gpa, atlas_w, total_h, .{ 0, 0, 0, 255 });
        defer merged_ground.deinit(gpa);
        merged_ground.paste(world_a_g.image, 0, 0);
        merged_ground.paste(va2_ground.image, 0, 512);
        for (ground_strips.items, 2..) |st, i| {
            const rect = bf_list.items[i].ground_atlas;
            merged_ground.paste(st.img, rect.x, rect.y);
        }
        const ground_png = try png.encode(gpa, merged_ground.width, merged_ground.height, merged_ground.pixels);
        defer gpa.free(ground_png);
        try out_dir.writeFile(io, .{ .sub_path = "ground.png", .data = ground_png });
    }

    // 5. Build all 423 Encounters in exact canonical order
    const titleJoin = struct {
        fn build(alloc: std.mem.Allocator, map: *std.StringHashMap(EnemyProfile), roster: []const []const u8) ![]const u8 {
            var seen = std.StringHashMap(void).init(alloc);
            var out: std.ArrayList(u8) = .empty;
            for (roster) |eid| {
                const nm = map.get(eid).?.name;
                if (seen.contains(nm)) continue;
                try seen.put(nm, {});
                if (out.items.len > 0) try out.appendSlice(alloc, " / ");
                try out.appendSlice(alloc, nm);
            }
            return out.toOwnedSlice(alloc);
        }
    }.build;

    const addWorldEncounters = struct {
        fn run(
            alloc: std.mem.Allocator,
            cache: *DiscFileCache,
            path: []const u8,
            lmap: []const LocalMapEntry,
            id_prefix: []const u8,
            bf_id: []const u8,
            only_indices: ?[]const usize,
            xp_tab: *const [30]u32,
            emap: *std.StringHashMap(EnemyProfile),
            elist: *std.ArrayList(Encounter),
            seen_e: *std.StringHashMap(void),
            bribe_mode: bool,
            title_prefix: ?[]const u8,
            music_omit_normal: bool,
            exp_party_size: u32,
        ) !void {
            const raw = try cache.get(path);
            const dir = try battle_ground.areaDirectory(raw, area_base);
            const raw_encs = try battle_ground.directoryEncounters(alloc, raw, dir.directory, area_base);
            var local_to_id: [256]?[]const u8 = @splat(null);
            for (lmap) |m| local_to_id[m.local] = m.id;

            for (raw_encs) |re| {
                if (only_indices) |only| {
                    if (std.mem.indexOfScalar(usize, only, re.index) == null) continue;
                }
                const enc_id = try std.fmt.allocPrint(alloc, "{s}{d}", .{ id_prefix, re.index });
                if (seen_e.contains(enc_id)) continue;

                // Ensure all roster slots resolve to supported enemies
                var ok = true;
                for (re.slots) |sl| {
                    const eid = local_to_id[sl.enemy_id] orelse {
                        ok = false;
                        break;
                    };
                    if (!emap.contains(eid)) {
                        ok = false;
                        break;
                    }
                }
                if (!ok) continue;
                try seen_e.put(enc_id, {});

                // World encounters preserve slot scan order (`[slot for slot in enc.slots]`)
                const roster = try alloc.alloc([]const u8, re.slots.len);
                const positions = try alloc.alloc(battle_ground.WorldVec, re.slots.len);
                const src_slots = try alloc.alloc(u8, re.slots.len);
                const rows = try alloc.alloc(Row, re.slots.len);
                const levels = try alloc.alloc(u8, re.slots.len);
                var raw_money_sum: i32 = 0;

                for (re.slots, 0..) |sl, k| {
                    const eid = local_to_id[sl.enemy_id].?;
                    roster[k] = eid;
                    positions[k] = sl.world;
                    src_slots[k] = sl.slot;
                    rows[k] = if (sl.slot < 3) .front else .back;
                    levels[k] = emap.get(eid).?.level;
                    raw_money_sum += readI16(raw, sl.stats_offset + 0x34);
                }

                const fl_word = readU32(raw, re.descriptor_offset + 12);
                const title = if (title_prefix) |tp|
                    try std.fmt.allocPrint(alloc, "{s}{d}", .{ tp, re.index })
                else if (std.mem.eql(u8, enc_id, "area_a_1"))
                    "First contact"
                else if (std.mem.eql(u8, enc_id, "area_a_2"))
                    "Three BonBons"
                else if (std.mem.eql(u8, enc_id, "area_a_5"))
                    "Wild boar"
                else if (std.mem.eql(u8, enc_id, "area_a_4"))
                    "Crows"
                else if (std.mem.eql(u8, enc_id, "area_a_6"))
                    "Red Soldier Ant"
                else if (std.mem.eql(u8, enc_id, "area_a_9"))
                    "Boar and Crows"
                else
                    try titleJoin(alloc, emap, roster);

                const music_str: ?Music = if (music_omit_normal)
                    battle_systems.encounterMusicOpt(fl_word)
                else
                    battle_systems.encounterMusic(fl_word);

                try elist.append(alloc, .{
                    .id = enc_id,
                    .title = title,
                    .enemies = roster,
                    .experience_per_member = if (bribe_mode) 0 else @intCast(battle_systems.awardPerMemberForParty(&systems_xp_placeholder, levels, exp_party_size)),
                    .positions = positions,
                    .source_slots = src_slots,
                    .escape_allowed = (fl_word & 0x80000000) == 0,
                    .enemy_rows = rows,
                    .battlefield = bf_id,
                    .music = music_str,
                    .bribe_cost = if (bribe_mode) @as(u32, @intCast(3 * raw_money_sum)) else null,
                });
                _ = xp_tab;
            }
        }
        var systems_xp_placeholder: [30]u32 = undefined;
    };
    addWorldEncounters.systems_xp_placeholder = systems.experience;

    const a_map_all = [_]LocalMapEntry{
        .{ .local = 1, .id = "bonbon" }, .{ .local = 2, .id = "mosquito" }, .{ .local = 3, .id = "crow" }, .{ .local = 4, .id = "wild_boar" }, .{ .local = 5, .id = "red_soldier_ant" },
    };
    // 5a. trial 1, 2, 5 -> area_a_1, area_a_2, area_a_5 (2-member party: Hero + Gremio)
    try addWorldEncounters.run(arena, &files, "DATA/01_AREA.A/A_DATA.BIN", &a_map_all, "area_a_", "world_a", &.{ 1, 2, 5 }, &systems.experience, &enemy_by_id, &encounters_list, &seen_enc_ids, false, null, true, 2);

    // 5b. endurance_4..9 (clones of encounters 0..2 without battlefield/music)
    for (0..6) |i| {
        const src_e = encounters_list.items[i % 3];
        const eid = try std.fmt.allocPrint(arena, "endurance_{d}", .{i + 4});
        try seen_enc_ids.put(eid, {});
        try encounters_list.append(arena, .{
            .id = eid,
            .title = try std.fmt.allocPrint(arena, "Endurance {d}: {s}", .{ i + 4, src_e.title }),
            .enemies = src_e.enemies,
            .experience_per_member = src_e.experience_per_member,
            .positions = src_e.positions,
            .source_slots = src_e.source_slots,
            .escape_allowed = src_e.escape_allowed,
            .enemy_rows = src_e.enemy_rows,
            .battlefield = null,
            .music = null,
        });
    }

    // 5c. remaining Area A (3,4,6,7,8,9)
    try addWorldEncounters.run(arena, &files, "DATA/01_AREA.A/A_DATA.BIN", &a_map_all, "area_a_", "world_a", null, &systems.experience, &enemy_by_id, &encounters_list, &seen_enc_ids, false, null, true, 6);

    // 5d. LATER_ENEMIES world formations (`append_later_enemies` with initial supported set)
    const b_map = [_]LocalMapEntry{ .{ .local = 1, .id = "killer_rabbit" }, .{ .local = 2, .id = "flying_squirrel" }, .{ .local = 3, .id = "beast_commander" }, .{ .local = 4, .id = "roc" } };
    const c_map = [_]LocalMapEntry{ .{ .local = 1, .id = "kobold_type_1" }, .{ .local = 2, .id = "kobold_type_2" }, .{ .local = 3, .id = "kobold_type_3" }, .{ .local = 4, .id = "strong_arm" } };
    const d_map_later = [_]LocalMapEntry{.{ .local = 2, .id = "mad_ivy" }};
    const e_map_later = [_]LocalMapEntry{ .{ .local = 3, .id = "hell_hound" }, .{ .local = 4, .id = "grave_master" } };
    const f_map_later = [_]LocalMapEntry{.{ .local = 1, .id = "ivy" }};
    const g_map_later = [_]LocalMapEntry{.{ .local = 2, .id = "grizzly_bear" }};
    const h_map_later = [_]LocalMapEntry{.{ .local = 1, .id = "rabbit_bird" }};
    const z_map_later = [_]LocalMapEntry{ .{ .local = 2, .id = "simurgh" }, .{ .local = 3, .id = "orc" } };

    try addWorldEncounters.run(arena, &files, "DATA/02_AREA.B/B_DATA.BIN", &[_]LocalMapEntry{ .{ .local = 2, .id = "flying_squirrel" }, .{ .local = 4, .id = "roc" } }, "area_b_", "world_b", null, &systems.experience, &enemy_by_id, &encounters_list, &seen_enc_ids, false, null, true, 6);
    try addWorldEncounters.run(arena, &files, "DATA/07_AREA.D/D_DATA.BIN", &d_map_later, "area_d_", "world_d", null, &systems.experience, &enemy_by_id, &encounters_list, &seen_enc_ids, false, null, true, 6);
    try addWorldEncounters.run(arena, &files, "DATA/08_AREA.E/E_DATA.BIN", &e_map_later, "area_e_", "world_e", null, &systems.experience, &enemy_by_id, &encounters_list, &seen_enc_ids, false, null, true, 6);
    try addWorldEncounters.run(arena, &files, "DATA/09_AREA.F/F_DATA.BIN", &f_map_later, "area_f_", "world_f", null, &systems.experience, &enemy_by_id, &encounters_list, &seen_enc_ids, false, null, true, 6);
    try addWorldEncounters.run(arena, &files, "DATA/10_AREA.G/G_DATA.BIN", &g_map_later, "area_g_", "world_g", null, &systems.experience, &enemy_by_id, &encounters_list, &seen_enc_ids, false, null, true, 6);
    try addWorldEncounters.run(arena, &files, "DATA/11_AREA.H/H_DATA.BIN", &h_map_later, "area_h_", "world_h", null, &systems.experience, &enemy_by_id, &encounters_list, &seen_enc_ids, false, null, true, 6);
    try addWorldEncounters.run(arena, &files, "DATA/15_AREA.Z/Z_DATA.BIN", &z_map_later, "area_z_", "world_z", null, &systems.experience, &enemy_by_id, &encounters_list, &seen_enc_ids, false, null, true, 6);

    // 5e. world_c_encounter_1..8 (`bribe_cost` mode)
    try addWorldEncounters.run(arena, &files, "DATA/06_AREA.C/C_DATA.BIN", &c_map, "world_c_encounter_", "world_c", null, &systems.experience, &enemy_by_id, &encounters_list, &seen_enc_ids, true, "Region C encounter ", true, 6);

    // 5f. area_b_1,5,7,8 (export_enemy_orders + rabbit -> `bribe_cost` mode)
    try addWorldEncounters.run(arena, &files, "DATA/02_AREA.B/B_DATA.BIN", &b_map, "area_b_", "world_b", null, &systems.experience, &enemy_by_id, &encounters_list, &seen_enc_ids, true, "Region B encounter ", true, 6);

    // 5g. Incremental remaining world formations (`ninja`, `dagon`, `whip_wolf`, `holly_fairy`, `area_magic`, `regional`)
    try addWorldEncounters.run(arena, &files, "DATA/15_AREA.Z/Z_DATA.BIN", &[_]LocalMapEntry{ .{ .local = 1, .id = "ninja_master" }, .{ .local = 2, .id = "simurgh" }, .{ .local = 3, .id = "orc" } }, "area_z_", "world_z", null, &systems.experience, &enemy_by_id, &encounters_list, &seen_enc_ids, false, null, true, 6);
    try addWorldEncounters.run(arena, &files, "DATA/10_AREA.G/G_DATA.BIN", &[_]LocalMapEntry{ .{ .local = 1, .id = "dagon" }, .{ .local = 2, .id = "grizzly_bear" } }, "area_g_", "world_g", null, &systems.experience, &enemy_by_id, &encounters_list, &seen_enc_ids, false, null, true, 6);
    try addWorldEncounters.run(arena, &files, "DATA/08_AREA.E/E_DATA.BIN", &[_]LocalMapEntry{ .{ .local = 1, .id = "whip_wolf" }, .{ .local = 3, .id = "hell_hound" }, .{ .local = 4, .id = "grave_master" } }, "area_e_", "world_e", null, &systems.experience, &enemy_by_id, &encounters_list, &seen_enc_ids, false, null, true, 6);
    try addWorldEncounters.run(arena, &files, "DATA/07_AREA.D/D_DATA.BIN", &[_]LocalMapEntry{ .{ .local = 1, .id = "holly_fairy" }, .{ .local = 2, .id = "mad_ivy" } }, "area_d_", "world_d", null, &systems.experience, &enemy_by_id, &encounters_list, &seen_enc_ids, false, null, true, 6);
    try addWorldEncounters.run(arena, &files, "DATA/08_AREA.E/E_DATA.BIN", &[_]LocalMapEntry{ .{ .local = 1, .id = "whip_wolf" }, .{ .local = 2, .id = "sorcerer" }, .{ .local = 3, .id = "hell_hound" }, .{ .local = 4, .id = "grave_master" } }, "area_e_", "world_e", null, &systems.experience, &enemy_by_id, &encounters_list, &seen_enc_ids, false, null, true, 6);
    try addWorldEncounters.run(arena, &files, "DATA/10_AREA.G/G_DATA.BIN", &[_]LocalMapEntry{ .{ .local = 1, .id = "dagon" }, .{ .local = 2, .id = "grizzly_bear" }, .{ .local = 3, .id = "siren" } }, "area_g_", "world_g", null, &systems.experience, &enemy_by_id, &encounters_list, &seen_enc_ids, false, null, true, 6);
    try addWorldEncounters.run(arena, &files, "DATA/11_AREA.H/H_DATA.BIN", &[_]LocalMapEntry{ .{ .local = 1, .id = "rabbit_bird" }, .{ .local = 3, .id = "earth_golem" } }, "area_h_", "world_h", null, &systems.experience, &enemy_by_id, &encounters_list, &seen_enc_ids, false, null, true, 6);
    try addWorldEncounters.run(arena, &files, "DATA/07_AREA.D/D_DATA.BIN", &[_]LocalMapEntry{ .{ .local = 1, .id = "holly_fairy" }, .{ .local = 2, .id = "mad_ivy" }, .{ .local = 3, .id = "creeper" } }, "area_d_", "world_d", null, &systems.experience, &enemy_by_id, &encounters_list, &seen_enc_ids, false, null, true, 6);
    try addWorldEncounters.run(arena, &files, "DATA/09_AREA.F/F_DATA.BIN", &[_]LocalMapEntry{ .{ .local = 1, .id = "ivy" }, .{ .local = 2, .id = "shadow_man" }, .{ .local = 3, .id = "mirage_f" } }, "area_f_", "world_f", null, &systems.experience, &enemy_by_id, &encounters_list, &seen_enc_ids, false, null, true, 6);
    try addWorldEncounters.run(arena, &files, "DATA/11_AREA.H/H_DATA.BIN", &[_]LocalMapEntry{ .{ .local = 1, .id = "rabbit_bird" }, .{ .local = 2, .id = "mirage_h" }, .{ .local = 3, .id = "earth_golem" } }, "area_h_", "world_h", null, &systems.experience, &enemy_by_id, &encounters_list, &seen_enc_ids, false, null, true, 6);

    // 5h. va2_s0_e11
    {
        const raw_encs = try battle_ground.directoryEncounters(arena, va2_data, va2_dir_off, room_base);
        const re = raw_encs[0];
        const sorted_slots = try arena.dupe(battle_ground.EncounterSlot, re.slots);
        std.mem.sort(battle_ground.EncounterSlot, sorted_slots, {}, struct {
            fn less(_: void, a: battle_ground.EncounterSlot, b: battle_ground.EncounterSlot) bool {
                return a.slot < b.slot;
            }
        }.less);
        const roster = try arena.alloc([]const u8, sorted_slots.len);
        const positions = try arena.alloc(battle_ground.WorldVec, sorted_slots.len);
        const src_slots = try arena.alloc(u8, sorted_slots.len);
        const rows = try arena.alloc(Row, sorted_slots.len);
        for (sorted_slots, 0..) |sl, k| {
            roster[k] = switch (sl.enemy_id) {
                1 => "empire_soldier_1",
                2 => "empire_soldier_2",
                else => "empire_soldier_3",
            };
            positions[k] = sl.world;
            src_slots[k] = sl.slot;
            rows[k] = if (sl.slot < 3) .front else .back;
        }
        try seen_enc_ids.put("va2_s0_e11", {});
        try encounters_list.append(arena, .{
            .id = "va2_s0_e11",
            .title = "Imperial Patrol",
            .enemies = roster,
            .experience_per_member = 0,
            .positions = positions,
            .source_slots = src_slots,
            .escape_allowed = (readU32(va2_data, re.descriptor_offset + 12) & 0x80000000) == 0,
            .enemy_rows = rows,
            .battlefield = "va2_s0",
            .music = .normal,
        });
    }

    // 5i. Route batches (`ENCOUNTER_BATCHES`)
    const appendAreaEncBatch = struct {
        fn run(
            alloc: std.mem.Allocator,
            raw: []const u8,
            dir_off: usize,
            bf_id: []const u8,
            id_prefix: []const u8,
            always_indexed: bool,
            lmap: *const std.AutoHashMap(u8, []const u8),
            extra_idx: ?usize,
            extra_title: ?[]const u8,
            extra_no_reward: bool,
            extra_finish: ?ScriptedFinish,
            xp_tab: *const [30]u32,
            emap: *std.StringHashMap(EnemyProfile),
            elist: *std.ArrayList(Encounter),
            seen_e: *std.StringHashMap(void),
        ) !void {
            const raw_encs = try battle_ground.directoryEncounters(alloc, raw, dir_off, room_base);
            for (raw_encs) |re| {
                const enc_id = if (always_indexed or raw_encs.len != 1)
                    try std.fmt.allocPrint(alloc, "{s}{d}", .{ id_prefix, re.index })
                else
                    id_prefix;
                if (seen_e.contains(enc_id)) continue;
                try seen_e.put(enc_id, {});

                const sorted_slots = try alloc.dupe(battle_ground.EncounterSlot, re.slots);
                std.mem.sort(battle_ground.EncounterSlot, sorted_slots, {}, struct {
                    fn less(_: void, a: battle_ground.EncounterSlot, b: battle_ground.EncounterSlot) bool {
                        return a.slot < b.slot;
                    }
                }.less);

                const roster = try alloc.alloc([]const u8, sorted_slots.len);
                const positions = try alloc.alloc(battle_ground.WorldVec, sorted_slots.len);
                const src_slots = try alloc.alloc(u8, sorted_slots.len);
                const rows = try alloc.alloc(Row, sorted_slots.len);
                const levels = try alloc.alloc(u8, sorted_slots.len);
                for (sorted_slots, 0..) |sl, k| {
                    const eid = lmap.get(sl.enemy_id).?;
                    roster[k] = eid;
                    positions[k] = sl.world;
                    src_slots[k] = sl.slot;
                    rows[k] = if (sl.slot < 3) .front else .back;
                    levels[k] = emap.get(eid).?.level;
                }

                const fl_word = readU32(raw, re.descriptor_offset + 12);
                var title = try titleJoin(alloc, emap, roster);
                var exp: u16 = @intCast(battle_systems.awardPerMember(xp_tab, levels));
                var rpol: RewardPolicy = .standard;
                var finish: ?ScriptedFinish = null;
                if (extra_idx != null and extra_idx.? == re.index) {
                    if (extra_title) |et| title = et;
                    if (extra_no_reward) {
                        rpol = .none;
                        exp = 0;
                    }
                    if (extra_finish) |ef| finish = ef;
                }

                try elist.append(alloc, .{
                    .id = enc_id,
                    .title = title,
                    .enemies = roster,
                    .experience_per_member = exp,
                    .positions = positions,
                    .source_slots = src_slots,
                    .escape_allowed = (fl_word & 0x80000000) == 0,
                    .enemy_rows = rows,
                    .battlefield = bf_id,
                    .music = battle_systems.encounterMusic(fl_word),
                    .reward_policy = rpol,
                    .scripted_finish = finish,
                });
            }
        }
    }.run;

    for (route_encounter_batches) |rb| {
        const raw = try files.get(rb.area_path);
        var lmap = std.AutoHashMap(u8, []const u8).init(arena);
        for (rb.local_map) |m| try lmap.put(m.local, m.id);
        try appendAreaEncBatch(arena, raw, rb.dir_off, rb.bf_id, rb.id_prefix, false, &lmap, rb.extra_idx, rb.extra_title, rb.extra_no_reward, rb.extra_finish, &systems.experience, &enemy_by_id, &encounters_list, &seen_enc_ids);
        const raw_encs = try battle_ground.directoryEncounters(arena, raw, rb.dir_off, room_base);
        const enc_ids = try arena.alloc([]const u8, raw_encs.len);
        for (raw_encs, 0..) |re, idx| {
            enc_ids[idx] = if (raw_encs.len == 1) rb.id_prefix else try std.fmt.allocPrint(arena, "{s}{d}", .{ rb.id_prefix, re.index });
        }
        const bk = try std.fmt.allocPrint(arena, "{s}:0x{x}", .{ std.fs.path.basename(rb.area_path), rb.dir_off });
        try dir_enc_ids.put(bk, enc_ids);
    }

    // 5j. Discovered area batches
    for (disc_batches.items) |db| {
        const raw = try files.get(db.area_path);
        try appendAreaEncBatch(arena, raw, db.dir_off, db.bf_id, db.prefix, true, &db.local_map, null, null, false, null, &systems.experience, &enemy_by_id, &encounters_list, &seen_enc_ids);
        const raw_encs = try battle_ground.directoryEncounters(arena, raw, db.dir_off, room_base);
        const enc_ids = try arena.alloc([]const u8, raw_encs.len);
        for (raw_encs, 0..) |re, idx| {
            enc_ids[idx] = try std.fmt.allocPrint(arena, "{s}{d}", .{ db.prefix, re.index });
        }
        const dk = try std.fmt.allocPrint(arena, "{s}:0x{x}", .{ std.fs.path.basename(db.area_path), db.dir_off });
        try dir_enc_ids.put(dk, enc_ids);
    }

    // 5k. toran_intruder (133, last encounter 422)
    {
        const donor = enemy_by_id.get("vh1_ninja_63074").?;
        const vb5a2 = try files.get("DATA/02_AREA.B/VB5A2.BIN");
        const rec = area_art.roomRecord(vb5a2, 4).?;
        const sec = area_art.sectionOffset(vb5a2, rec.section).?;
        const sdir = try battle_ground.scriptedDirectory(vb5a2, sec, 0, room_base);
        const formations = try battle_ground.directoryEncounters(arena, vb5a2, sdir, room_base);
        const slot = formations[0].slots[0];
        const off = slot.stats_offset;
        const flags = readU16(vb5a2, off + 38);

        try recordEnemy(arena, &enemies_list, &enemy_by_id, .{
            .id = "toran_intruder",
            .name = "Intruder",
            .max_hp = readU16(vb5a2, off + 18),
            .level = vb5a2[off + 16],
            .money = 0,
            .stats = .{
                .attack = readU16(vb5a2, off + 20),
                .skill = readU16(vb5a2, off + 22),
                .defense = readU16(vb5a2, off + 24),
                .speed = readU16(vb5a2, off + 26),
                .magic = vb5a2[off + 28],
                .luck = vb5a2[off + 29],
            },
            .sprite = donor.sprite,
            .foot_offset_y = donor.foot_offset_y,
            .attack = donor.attack,
            .motion = donor.motion,
            .affinities = buildAffinities(vb5a2[off .. off + 64]),
            .fire_affinity = affinity_names[vb5a2[off + 32]],
            .other_affinity = affinity_names[vb5a2[off + 37]],
            .death_immune = (flags & 0x4000) != 0,
            .airborne = (flags & 32) != 0,
            .target_policy = .front_first,
            .action_policy = .attack,
        });

        try seen_enc_ids.put("toran_intruder", {});
        try encounters_list.append(arena, .{
            .id = "toran_intruder",
            .title = "Castle Intruder",
            .enemies = &.{"toran_intruder"},
            .experience_per_member = 0,
            .positions = &.{slot.world},
            .enemy_rows = &.{.front},
            .source_slots = &.{0},
            .escape_allowed = false,
            .battlefield = "va3_raid",
            .reward_policy = .none,
            .scripted_finish = .{ .after_round = 3, .wait_ticks = 12 },
            .music = .normal,
        });
    }

    var unite_graphics: []battle_trial_graphics.UniteGraphic = &.{};
    var compacted_atlas: ?battle_art.SpriteAtlas = null;
    defer if (compacted_atlas) |*ca| ca.deinit();

    if (full) {
        const battle_bin = try files.get("DATA/00_INIT/BATTLE.BIN");
        const unites_pkt = try battle_enemy_specials.compileFullUnites(arena, main.body, char_out.templates.templates, &files, battle_bin);
        const unites_zon = try zon.stringifyCompactAlloc(gpa, unites_pkt);
        defer gpa.free(unites_zon);
        try out_dir.writeFile(io, .{ .sub_path = "unites.zon", .data = unites_zon });

        var scenes_map = try battle_trial_graphics.buildPartyUniteScenes(
            arena,
            main.body,
            char_out.templates.templates,
            &files,
            unites_pkt.unites,
            &actor_atlas,
        );
        for (party_list.items) |*p| {
            if (scenes_map.get(p.id)) |scs| p.unite_scenes = scs;
        }

        unite_graphics = try battle_trial_graphics.buildUniteGraphics(
            arena,
            main.body,
            char_out.templates.templates,
            early_ids.items,
            late_ids.items,
            &files,
            unites_pkt,
            &actor_atlas,
        );

        var pose_ptrs: std.ArrayList(*battle_art.PackedPose) = .empty;
        for (party_list.items) |*p| {
            try pose_ptrs.append(arena, &p.sprite);
            for (p.attack) |*f| try pose_ptrs.append(arena, &f.pose);
            if (p.cast) |cs| for (cs) |*f| try pose_ptrs.append(arena, &f.pose);
            for (p.revival_art.down.frames) |*f| try pose_ptrs.append(arena, &f.pose);
            for (p.revival_art.recovery.frames) |*f| try pose_ptrs.append(arena, &f.pose);
            for (p.item_art.idle.frames) |*f| try pose_ptrs.append(arena, &f.pose);
            for (p.item_art.prepare.frames) |*f| try pose_ptrs.append(arena, &f.pose);
            for (p.item_art.hold.frames) |*f| try pose_ptrs.append(arena, &f.pose);
            for (p.item_art.recover.frames) |*f| try pose_ptrs.append(arena, &f.pose);
            for (p.unite_scenes) |*sc| {
                for (sc.track.attack) |*f| try pose_ptrs.append(arena, &f.pose);
                if (sc.track.trail) |*tr| for (tr.poses) |*tp| try pose_ptrs.append(arena, tp);
            }
        }
        for (enemies_list.items) |*e| {
            try pose_ptrs.append(arena, &e.sprite);
            for (e.attack) |*f| try pose_ptrs.append(arena, &f.pose);
        }
        for (wa_scenery) |*se| try pose_ptrs.append(arena, &se.sprite);
        for (bf_list.items) |bf| for (bf.scenery) |*se| try pose_ptrs.append(arena, &se.sprite);
        for (unite_graphics) |ug| {
            for (ug.poses) |*gp| {
                try pose_ptrs.append(arena, &gp.sprite);
                if (gp.ordinary) |*o| try pose_ptrs.append(arena, o);
                if (gp.white) |*w| try pose_ptrs.append(arena, w);
                if (gp.flash) |*fl| for (fl) |*f| try pose_ptrs.append(arena, f);
                if (gp.trail) |*tr| for (tr) |*t| try pose_ptrs.append(arena, t);
                if (gp.pieces) |pcs| for (pcs) |*pc| try pose_ptrs.append(arena, pc);
            }
        }

        compacted_atlas = try battle_trial_graphics.repackAtlas(gpa, &actor_atlas, pose_ptrs.items);

        var route_disc_hurt_sources: std.ArrayList(battle_spell_assets.HurtEnemySource) = .empty;
        for (all_route_specs.items) |spec| {
            try route_disc_hurt_sources.append(arena, .{
                .id = spec.stable_id,
                .path = spec.area_path,
                .base = spec.base,
                .rec_off = @intCast(spec.rec_va - spec.base),
                .anim_indices = spec.anim_indices,
            });
        }
        const spells_pkt = try battle_spell_assets.buildSpellsPackage(
            arena,
            main.body,
            char_out.templates.templates,
            &files,
            &va2_hurt_sources,
            route_disc_hurt_sources.items,
        );
        try out_dir.writeFile(io, .{ .sub_path = "spells.zon", .data = spells_pkt.spells_zon });
        try out_dir.writeFile(io, .{ .sub_path = "spell_effects.png", .data = spells_pkt.spell_effects_png });

        const covered_rooms = [_][]const u8{
            "va8_room_0",  "va8_room_1", "va8_room_2",  "va8_room_3",  "va8_room_4",
            "va8_room_6",  "va8_room_7", "va8_room_8",  "va8_room_9",  "va4_room_1",
            "va4_room_2",  "va4_room_3", "va4_room_12", "va7_room_0",  "va7_room_1",
            "va7_room_2",  "va7_room_3", "va7_room_4",  "va7_room_5",  "va7_room_6",
            "va7_room_7",  "va7_room_8", "va7_room_9",  "va7_room_10", "va7_room_11",
            "va7_room_12", "vb6_room_1", "vb6_room_2",  "vb6_room_3",  "vb6_room_4",
            "vb6_room_5",  "world_a",    "world_b",
        };
        const GroupAcc = struct {
            rate: u8,
            thr: u8,
            encounters: []const []const u8,
            rooms: std.ArrayList([]const u8),
        };
        var group_map = std.StringHashMap(usize).init(arena);
        var groups_acc: std.ArrayList(GroupAcc) = .empty;
        for (room_entries.items) |re| {
            var covered = false;
            for (covered_rooms) |c_id| {
                if (std.mem.eql(u8, c_id, re.id)) {
                    covered = true;
                    break;
                }
            }
            if (covered) continue;
            const enc_ids = dir_enc_ids.get(re.dir_key) orelse continue;
            if (enc_ids.len == 0) continue;
            var key_buf: std.ArrayList(u8) = .empty;
            try key_buf.appendSlice(arena, try std.fmt.allocPrint(arena, "{d}:{d}", .{ re.rate, re.thr }));
            for (enc_ids) |eid| {
                try key_buf.append(arena, '\x00');
                try key_buf.appendSlice(arena, eid);
            }
            const g_key = try key_buf.toOwnedSlice(arena);
            if (group_map.get(g_key)) |g_idx| {
                try groups_acc.items[g_idx].rooms.append(arena, re.id);
            } else {
                const g_idx = groups_acc.items.len;
                var rl: std.ArrayList([]const u8) = .empty;
                try rl.append(arena, re.id);
                try groups_acc.append(arena, .{ .rate = re.rate, .thr = re.thr, .encounters = enc_ids, .rooms = rl });
                try group_map.put(g_key, g_idx);
            }
        }
        const room_groups = try arena.alloc(RoomGroup, groups_acc.items.len);
        for (groups_acc.items, 0..) |g, i| {
            room_groups[i] = .{
                .rooms = g.rooms.items,
                .rate = g.rate,
                .counter_threshold = g.thr,
                .encounters = g.encounters,
            };
        }
        std.mem.sort(RoomGroup, room_groups, {}, struct {
            fn less(_: void, a: RoomGroup, b: RoomGroup) bool {
                return std.mem.order(u8, a.rooms[0], b.rooms[0]) == .lt;
            }
        }.less);
        const prov_doc = ProvenanceDocument{
            .schema = "suikoden-battle-discovery-provenance/1",
            .disc_encounters = .{ .room_groups = room_groups },
        };
        const prov_zon = try zon.stringifyCompactAlloc(arena, prov_doc);
        try out_dir.writeFile(io, .{ .sub_path = "provenance.zon", .data = prov_zon });
    }

    // 6. Write actors.png
    const cropped_actors = if (compacted_atlas) |*ca| ca.shelf.croppedPixels() else actor_atlas.shelf.croppedPixels();
    {
        const actors_png = try png.encode(gpa, cropped_actors.width, cropped_actors.height, cropped_actors.pixels);
        defer gpa.free(actors_png);
        try out_dir.writeFile(io, .{ .sub_path = "actors.png", .data = actors_png });
    }

    // 7. Write trial.zon (full) or trial_core.zon
    const party_pos = try battle_ground.partyWorldPositions(main.body);
    const cam = try battle_ground.canonicalCamera(main.body);
    const sprite_scale = try battle_ground.canonicalSpriteScale(main.body);
    const doc = TrialDocument{
        .schema = "suikoden-battle-trial/46",
        .atlas = "actors.png",
        .background = "floor.png",
        .party = party_list.items,
        .enemies = enemies_list.items,
        .encounters = encounters_list.items,
        .party_positions = party_pos,
        .formation_slots = party_pos,
        .sprite_scale = sprite_scale,
        .scenery = wa_scenery,
        .ground = Ground{
            .across = world_a_g.mesh.across,
            .down = world_a_g.mesh.down,
            .vertices = world_a_g.mesh.vertices,
            .tiles = world_a_g.mesh.tiles,
        },
        .camera = cam,
        .systems = systems,
        .protection = protection,
        .initial_party = [_][]const u8{ "hero", "gremio", "pahn", "viktor", "yam_koo", "tai_ho" },
        .unite_graphics = unite_graphics,
        .medicine_timings = medicine_list.items,
        .round_start = round_start,
        .battlefields = bf_list.items,
    };

    const zon_bytes = try zon.stringifyDenseAlloc(arena, doc);
    try out_dir.writeFile(io, .{ .sub_path = if (full) "trial.zon" else "trial_core.zon", .data = zon_bytes });
}

test "battle_core money decode matches Python" {
    var rec: [64]u8 = @splat(0);
    std.mem.writeInt(i16, rec[52..54], 15, .little);
    try std.testing.expectEqual(@as(i32, 100), decodeMoney(&rec));
    std.mem.writeInt(i16, rec[52..54], 240, .little);
    try std.testing.expectEqual(@as(i32, 240), decodeMoney(&rec));
}
