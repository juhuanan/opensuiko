//! Native shop/items compiler -- the Zig counterpart of
//! `kit/tools/export_shop.py` (+ the `item_tables.py`, `preparation.py`,
//! `battle_bin.py` and `journey_battle.py` slices it consumes). The Python
//! exporter is the NA 1.1 reference oracle.
//!
//! The shop reads the selected disc's VB6.BIN, MAIN.EXE and BATTLE.BIN.
//! shop_layout.zig resolves the linked tables and instructions for each
//! English PS1 release. The NA 1.1 addresses here name the reference sites.
//!
//! The float particle tables are exact dyadic rationals (k / 4096 and
//! k / 8192); they are computed as exact integer numerators and printed
//! through the JSON writer's `dyadic` formatter, which reproduces Python's
//! float repr for these magnitudes without any float arithmetic.

const std = @import("std");
const catalog = @import("catalog.zig");
const disc = @import("disc.zig");
const item_ids = @import("item_ids.zig");
const ps1 = @import("ps1_release.zig");
const ps1_reader = @import("ps1_reader.zig");
const shop_layout = @import("shop_layout.zig");
const Layout = shop_layout.Layout;
const japanese_text = @import("japanese_text.zig");
const text = @import("text.zig");
const zon = @import("zon_fmt.zig");

const main_header = catalog.psx_header_size;
pub const main_base = catalog.main_base;

// DATA/00_INIT/BATTLE.BIN -- section 0's f-table record 5 holds the
// balloon burst animation record.
const battle_path = "DATA/00_INIT/BATTLE.BIN";
const battle_size = 91451;
const battle_base: u32 = 0x800AA000;

// The item-id -> record pointer array and its bounded region
// (item_tables.py: 181 words, ids 1..179).
const item_ptr_table: u32 = 0x80167658;
const item_region_lo: u32 = 0x801686CC;
const item_region_hi: u32 = 0x8016A0E0;
const item_ptr_last = 179;

// Per-record field offsets (item_tables.py).
const item_price_off = 0x18;
const item_class_off = 0x1C;
const item_kind_off = 0x1E;

// Per-class handler table, indexed by the class byte.
const handler_table: u32 = 0x80167928;

// The rune mapping table (29 rows after the sentinel) and the rune
// pointer table its rows index into.
const rune_mapping_table: u32 = 0x8016B080;
const rune_pointer_table: u32 = 0x8016A0E0;

// The shared Q12 sine table effect_sine reads.
const sine_table: u32 = 0x801765BC;

// Appraiser: the fee immediate and the per-band "unidentified" labels.
const appraisal_fee_word: u32 = 0x800DBC58;
const appraisal_labels = [3]struct { band: u16, label: u32 }{
    .{ .band = 0x1000, .label = 0x8016BC68 },
    .{ .band = 0x2000, .label = 0x8016BC70 },
    .{ .band = 0x4000, .label = 0x8016BC7C },
};

// The shop service script in room 9's third entity stream, pinned like
// the inn compiler pins its script.
const shop_script_bytes = [4]u8{ 0x43, 0x02, 0x00, 0xFD };
const shop_room = 9;
const shop_entity = 2;
const entity_stride = 24;
const stock_ids = [4]u8{ 25, 72, 71, 143 };

// Shared item-battle lifecycle words, validated on every battle_use call.
const shared_lifecycle_words = [_]shop_layout.WordPin{
    .{ .addr = 0x800F0788, .word = 0x24C6C2F0, .operand = .{ .low16 = 0x8016C2F0 } },
    .{ .addr = 0x800F082C, .word = 0x24C6C314, .operand = .{ .low16 = 0x8016C314 } },
    .{ .addr = 0x800F08F4, .word = 0x24C6C390, .operand = .{ .low16 = 0x8016C390 } },
    .{ .addr = 0x800F09C4, .word = 0x24C6C3B8, .operand = .{ .low16 = 0x8016C3B8 } },
    .{ .addr = 0x800F247C, .word = 0x3402001E },
    .{ .addr = 0x800F2784, .word = 0x2442FFFC },
    .{ .addr = 0x800F278C, .word = 0x28420081 },
    .{ .addr = 0x800F2938, .word = 0x3402001E },
    .{ .addr = 0x800F29D0, .word = 0x2442FFFF },
    .{ .addr = 0x800F2CD8, .word = 0x3063FFFE },
    .{ .addr = 0x800F2F18, .word = 0x34050005 },
    .{ .addr = 0x800F2F44, .word = 0x14400007 },
    .{ .addr = 0x800F2F54, .word = 0x24423084, .operand = .{ .low16 = 0x800F3084 } },
};

const ConsumablePin = struct {
    item_id: u8,
    stable_id: []const u8,
    heal_hp: u32,
    cure: ?[]const u8,
    field_effect: u32,
    battle_callback: u32,
};

const consumable_pins = [4]ConsumablePin{
    .{ .item_id = 25, .stable_id = "medicine", .heal_hp = 100, .cure = null, .field_effect = 0x800D0B74, .battle_callback = 0x800F0708 },
    .{ .item_id = 26, .stable_id = "antitoxin", .heal_hp = 0, .cure = "poison", .field_effect = 0x800D0C08, .battle_callback = 0x800F0850 },
    .{ .item_id = 71, .stable_id = "needle", .heal_hp = 0, .cure = "balloon", .field_effect = 0x800D0C60, .battle_callback = 0x800F0920 },
    .{ .item_id = 72, .stable_id = "mega_medicine", .heal_hp = 500, .cure = null, .field_effect = 0x800D0CD8, .battle_callback = 0x800F07AC },
};

// Dragon seal incense (item 80): the whole record is pinned.
const dragon_item_id = 80;
const dragon_name = "Dragon seal incense";
const dragon_price: u32 = 0;
const dragon_flags: u16 = 12;
const dragon_uses: u8 = 0;
const dragon_kind: u8 = 11;
const dragon_callback: u32 = 0x800F09F0;
const dragon_lifecycle_words = [_]shop_layout.WordPin{
    .{ .addr = 0x800D1268, .word = 0x2463AB28, .operand = .{ .low16 = 0x8016AB28 } },
    .{ .addr = 0x800F0AD4, .word = 0x24C6C3DC, .operand = .{ .low16 = 0x8016C3DC } },
    .{ .addr = 0x800F0AD8, .word = 0x0C038E08, .operand = .jump },
    .{ .addr = 0x800F21F8, .word = 0x1062000D },
    .{ .addr = 0x800F21FC, .word = 0x2402FFCE },
    .{ .addr = 0x800F2230, .word = 0xAE830000 },
    .{ .addr = 0x800F2238, .word = 0x2631C380, .operand = .{ .low16 = 0x8016C380 } },
    .{ .addr = 0x800F5270, .word = 0x18400009 },
};
const dragon_recipient: u32 = 0x8016C3DC;
const dragon_help: u32 = 0x8016AB28;

// Sacrificial Buddha (item 83): the record and the whole KO lifecycle are
// pinned; the words table doubles as the provenance "words" map.
const buddha_item_id = 83;
const buddha_name = "Sacrificial Buddha";
const buddha_price: u32 = 5000;
const buddha_flags: u16 = 0;
const buddha_uses: u8 = 1;
const buddha_kind: u8 = 0;
const buddha_callback: u32 = 0;
const buddha_recipient: u32 = 0x8016C400;
const buddha_help = "only during battles";

const buddha_words = [_]shop_layout.WordPin{
    .{ .addr = 0x800E0A7C, .word = 0x0C038D63, .operand = .jump },
    .{ .addr = 0x800E0A9C, .word = 0x1C600009 },
    .{ .addr = 0x800E0AAC, .word = 0x14400029 },
    .{ .addr = 0x800E0AB4, .word = 0x0C038B24, .operand = .jump },
    .{ .addr = 0x800E2CB4, .word = 0x34020004 },
    .{ .addr = 0x800E2CF0, .word = 0x34060053 },
    .{ .addr = 0x800E2D08, .word = 0x0C032902, .operand = .jump },
    .{ .addr = 0x800E2D18, .word = 0x24C6C400, .operand = .{ .low16 = 0x8016C400 } },
    .{ .addr = 0x800E2D24, .word = 0x08038B65, .operand = .jump },
    .{ .addr = 0x800E2D48, .word = 0x0C0381DE, .operand = .jump },
    .{ .addr = 0x800E2D54, .word = 0x2A020009 },
    .{ .addr = 0x800E2D7C, .word = 0xA0430045 },
    .{ .addr = 0x8016BB88, .word = 0x800F3170, .operand = .pointer },
    .{ .addr = 0x8016BB8C, .word = 0x800F32D4, .operand = .pointer },
    .{ .addr = 0x800F31FC, .word = 0x90450000 },
    .{ .addr = 0x800F3214, .word = 0x34050080 },
    .{ .addr = 0x800E1F50, .word = 0x0C038811, .operand = .jump },
    .{ .addr = 0x800E2050, .word = 0xA0850000 },
    .{ .addr = 0x800E206C, .word = 0xA0800002 },
    .{ .addr = 0x800F3218, .word = 0x34630004 },
    .{ .addr = 0x800F3224, .word = 0x00003021 },
    .{ .addr = 0x800F3228, .word = 0x00003821 },
    .{ .addr = 0x800F3234, .word = 0x2A220004 },
    .{ .addr = 0x800F3270, .word = 0x3C020003 },
    .{ .addr = 0x800F3274, .word = 0x34422000 },
    .{ .addr = 0x800F3280, .word = 0x3402003C },
    .{ .addr = 0x800F32A0, .word = 0x24421DA4, .operand = .{ .low16 = 0x800F1DA4 } },
    .{ .addr = 0x800F1E18, .word = 0x2442FFFF },
    .{ .addr = 0x800F1E1C, .word = 0x1C400011 },
    .{ .addr = 0x800F1E24, .word = 0x340200FF },
    .{ .addr = 0x800F1E4C, .word = 0x24421FCC, .operand = .{ .low16 = 0x800F1FCC } },
    .{ .addr = 0x800F19DC, .word = 0x0043001A },
    .{ .addr = 0x800F19C8, .word = 0xAE200154 },
    .{ .addr = 0x800F1A18, .word = 0x001310C0 },
    .{ .addr = 0x800F1A54, .word = 0x0C05423B, .operand = .jump },
    .{ .addr = 0x800F1A64, .word = 0x00031B03 },
    .{ .addr = 0x800F1A98, .word = 0x0C054204, .operand = .jump },
    .{ .addr = 0x800F1AA8, .word = 0x00031B03 },
    .{ .addr = 0x800F1AC0, .word = 0xAE400008 },
    .{ .addr = 0x800F20BC, .word = 0x2442FFFC },
    .{ .addr = 0x800F20C4, .word = 0x28420081 },
    .{ .addr = 0x800F20E0, .word = 0x34020063 },
    .{ .addr = 0x800F20F8, .word = 0x0C038ACF, .operand = .jump },
    .{ .addr = 0x800F3344, .word = 0x000517C2 },
    .{ .addr = 0x800F3348, .word = 0x00A22821 },
    .{ .addr = 0x800F334C, .word = 0x00052843 },
    .{ .addr = 0x800F3350, .word = 0x0C038595, .operand = .jump },
    .{ .addr = 0x800E16E8, .word = 0x30428000 },
    .{ .addr = 0x800E177C, .word = 0xA462004E },
};

// Trade goods: straight item records with zero class flags and a price.
const trade_good_ids = [6]u8{ 100, 101, 160, 161, 162, 163 };

const actor_script = @import("actor_script.zig");

pub const Error = error{
    SourceDigestMismatch,
    SourceShort,
    PointerOutsideSource,
    ShopServiceChanged,
    ShopStockChanged,
    UnsupportedItemDescriptor,
    ItemCallbackChanged,
    ItemLifecycleChanged,
    UnsupportedFieldItemEffect,
    DragonRecordChanged,
    DragonLifecycleChanged,
    DragonRecipientChanged,
    DragonHelpChanged,
    BuddhaRecordChanged,
    BuddhaLifecycleChanged,
    BuddhaRecipientChanged,
    BuddhaHelpChanged,
    UnsupportedItemFlags,
    UnexpectedTradeGood,
    NameNotText,
    ScriptOutsideSource,
    UnsupportedScriptOp,
    UnterminatedScript,
    NegativeInlineOperand,
    ScriptMismatch,
    BalloonBurstChanged,
    BattleSectionChanged,
    BattlePointerOutside,
    EmptyDescriptor,
    DyadicOverflow,
};

const readU16 = ps1_reader.readU16;
const readU32 = ps1_reader.readU32;

const toOffset = ps1_reader.toOffset;

/// MAIN.EXE body access (maindec.mword semantics).
fn mword(body: []const u8, va: u32) !u32 {
    return readU32(body, try toOffset(main_base, va, body.len));
}

fn mhalf(body: []const u8, va: u32) !u16 {
    return readU16(body, try toOffset(main_base, va, body.len));
}

/// `item_tables.name_at`: the NUL-terminated game-text name at `addr`, or
/// null when the bytes are not a name.
fn nameAt(allocator: std.mem.Allocator, body: []const u8, va: u32, limit: usize) !?[]const u8 {
    const start = try toOffset(main_base, va, body.len);
    if (!text.isTextByte(body[start])) return null;
    var end = start;
    while (end < start + limit and end < body.len and text.isTextByte(body[end])) end += 1;
    const min_raw: usize = if (text.active_charmap != null) 1 else 3;
    if (end >= start + limit or end >= body.len or body[end] != 0 or end - start < min_raw) return null;
    const decoded = try text.decodeText(allocator, body, start);
    if (decoded.len == 0 or (text.active_charmap != null and decoded.len < 2)) return null;
    const first = decoded[0];
    const alnum = (first >= 'a' and first <= 'z') or (first >= 'A' and first <= 'Z') or (first >= '0' and first <= '9') or (text.active_charmap != null and first >= 0xC0);
    if (!alnum) return null;
    return decoded;
}

/// `preparation.stable_id`: lowercase, non [a-z0-9] runs collapsed to '_',
/// leading and trailing '_' stripped.
pub fn stableId(allocator: std.mem.Allocator, name: []const u8) ![]const u8 {
    var out: std.ArrayList(u8) = .empty;
    // The trimmed view is duped before this defer frees the scratch buffer.
    defer out.deinit(allocator);
    for (name) |c| {
        const lower = std.ascii.toLower(c);
        const alphanumeric = (lower >= 'a' and lower <= 'z') or (lower >= '0' and lower <= '9');
        if (alphanumeric) {
            try out.append(allocator, lower);
        } else if (out.items.len > 0 and out.items[out.items.len - 1] != '_') {
            try out.append(allocator, '_');
        }
    }
    var result: []const u8 = out.items;
    while (result.len > 0 and result[result.len - 1] == '_') result = result[0 .. result.len - 1];
    while (result.len > 0 and result[0] == '_') result = result[1..];
    return allocator.dupe(u8, result);
}

const ItemRecord = struct {
    id: u16,
    addr: u32,
    name: []const u8,
    price: u32,
    /// The full class word at +0x1C: equipment bits 0xE0, appraisal bands
    /// 0x7000, and the usable/target/battle bits 2/4/8.
    flags: u16,
    class: u8,
    kind: u16,
};

/// `item_tables.items()`: the 179 item records in id order.
pub fn itemRecords(allocator: std.mem.Allocator, body: []const u8) ![]ItemRecord {
    return itemRecordsFor(allocator, body, .north_america_1_1);
}

fn itemPriceOffset(layout: Layout) u32 {
    return if (layout.isJapanese()) 0x10 else item_price_off;
}

fn itemClassOffset(layout: Layout) u32 {
    return if (layout.isJapanese()) 0x14 else item_class_off;
}

fn itemKindOffset(layout: Layout) u32 {
    return if (layout.isJapanese()) 0x16 else item_kind_off;
}

fn decodeItemNameFor(allocator: std.mem.Allocator, body: []const u8, va: u32, layout: Layout) ![]const u8 {
    if (layout.isJapanese()) {
        const off = try toOffset(main_base, va, body.len);
        if (off + 16 > body.len) return error.SourceShort;
        return japanese_text.itemName(allocator, body[off..][0..16]);
    }
    return (try nameAt(allocator, body, va, 0x18)) orelse error.NameNotText;
}

fn stableIdFor(allocator: std.mem.Allocator, layout: Layout, item_id: u16, name: []const u8) ![]const u8 {
    if (layout.isJapanese() or text.active_pal_translation != null) {
        const key = item_ids.canonicalKey(item_id) orelse return error.NameNotText;
        return allocator.dupe(u8, key);
    }
    return stableId(allocator, name);
}

fn itemRecordsFor(allocator: std.mem.Allocator, body: []const u8, layout: Layout) ![]ItemRecord {
    const records = try allocator.alloc(ItemRecord, item_ptr_last);
    const price_off = itemPriceOffset(layout);
    const class_off = itemClassOffset(layout);
    const kind_off = itemKindOffset(layout);
    for (0..item_ptr_last) |i| {
        const addr = try mword(body, layout.address(item_ptr_table) + 4 * @as(u32, @intCast(i + 1)));
        if (addr < layout.address(item_region_lo) or addr >= layout.address(item_region_hi)) return error.PointerOutsideSource;
        const name = try decodeItemNameFor(allocator, body, addr, layout);
        records[i] = .{
            .id = @intCast(i + 1),
            .addr = addr,
            .name = name,
            .price = try mword(body, addr + price_off),
            .flags = try mhalf(body, addr + class_off),
            .class = @truncate(try mhalf(body, addr + class_off)),
            .kind = try mhalf(body, addr + kind_off),
        };
    }
    return records;
}

const RuneBinding = struct {
    rune: u16,
    pointer: u32,
    crystal: u16,
    id: []const u8,
    name: []const u8,
    price: u32,
    restricted: bool,
};

/// `preparation.rune_bindings()`: the 29 mapping rows after the sentinel.
fn runeBindings(allocator: std.mem.Allocator, body: []const u8, layout: Layout) ![]RuneBinding {
    const bindings = try allocator.alloc(RuneBinding, 29);
    const price_off = itemPriceOffset(layout);
    const restricted_off: u32 = if (layout.isJapanese()) 0x0E else 22;
    for (1..30) |index| {
        const row_offset = try toOffset(main_base, layout.address(rune_mapping_table), body.len);
        const rune = try readU16(body, row_offset + index * 4);
        const crystal = try readU16(body, row_offset + index * 4 + 2);
        const pointer = try mword(body, layout.address(rune_pointer_table) + 4 * @as(u32, rune));
        const item_pointer = try mword(body, layout.address(item_ptr_table) + 4 * @as(u32, crystal));
        const name = try decodeItemNameFor(allocator, body, item_pointer, layout);
        bindings[index - 1] = .{
            .rune = rune,
            .pointer = pointer,
            .crystal = crystal,
            .id = try stableIdFor(allocator, layout, crystal, name),
            .name = name,
            .price = try mword(body, item_pointer + price_off),
            .restricted = (try mhalf(body, pointer + restricted_off)) & 0x8000 != 0,
        };
    }
    return bindings;
}

const ScriptCommand = actor_script.Op;

fn scriptAt(allocator: std.mem.Allocator, body: []const u8, offset: usize) ![]ScriptCommand {
    return actor_script.decode(ScriptCommand, allocator, body, offset) catch |err| switch (err) {
        error.ActorScriptOutsideSource, error.SourceShort => error.ScriptOutsideSource,
        error.NegativeInlineOperandCount => error.NegativeInlineOperand,
        error.UnsupportedActorScript => error.UnsupportedScriptOp,
        error.UnterminatedActorScript => error.UnterminatedScript,
        else => err,
    };
}

fn expectScript(actual: []const ScriptCommand, expected: []const [3]i16) !void {
    // expected rows: { op, first arg, second arg or sentinel } -- only the
    // scripts the shop pins are compared, and they are fully specified.
    if (actual.len != expected.len) return error.ScriptMismatch;
    for (actual, expected) |command, want| {
        if (command.op != want[0]) return error.ScriptMismatch;
        if (command.op == 0) {
            if (command.args.len != 0) return error.ScriptMismatch;
            continue;
        }
        if (command.args.len < 1 or command.args[0] != want[1]) return error.ScriptMismatch;
        if (want[2] != -1 and (command.args.len < 2 or command.args[1] != want[2])) return error.ScriptMismatch;
    }
}

const dragon_script = [_][3]i16{
    .{ 15, 0, 1 },   .{ 30, 2, -1 }, .{ 35, 0, 9 }, .{ 34, 1290, -1 },
    .{ 31, 99, -1 }, .{ 3, 1, -1 },  .{ 16, 0, 1 }, .{ 0, 0, 0 },
};

const buddha_script = [_][3]i16{
    .{ 15, 0, 1 },  .{ 4, 3, -1 },     .{ 3, 15, -1 },  .{ 30, 0, -1 },
    .{ 35, 0, 6 },  .{ 34, 2068, -1 }, .{ 31, 99, -1 }, .{ 3, 1, -1 },
    .{ 30, 0, -1 }, .{ 35, 0, 7 },     .{ 31, 99, -1 }, .{ 4, 2, -1 },
    .{ 3, 10, -1 }, .{ 4, 0, -1 },     .{ 16, 0, 1 },   .{ 0, 0, 0 },
};

/// The Q12 sine lookup `export_spell_scenes.effect_sine` reads.
fn effectSine(body: []const u8, layout: Layout, angle_in: u32) !i32 {
    const angle = angle_in & 4095;
    const is_1024 = layout == .north_america_1_0 or layout == .japan_original;
    const negative = if (is_1024) angle >= 2048 else angle > 2048;
    const sign: i32 = if (negative) -1 else 1;
    const half = if (negative) angle - 2048 else angle;
    // NA 1.0 and Original Japan reflect around sample 1023. NA 1.1, JP 1.1,
    // and Europe include the quarter-turn endpoint at sample 1024.
    const reflection: u32 = if (is_1024) 2047 else 2048;
    const index = if (half < 1024) half else reflection - half;
    const offset = try toOffset(main_base, layout.address(sine_table) + 2 * index, body.len);
    const value: i32 = std.mem.readInt(i16, body[offset..][0..2], .little);
    return sign * value;
}

/// `battle_bin` section 0's f-table record 5: the balloon's non-looping
/// burst duration in animation updates.
fn balloonBurstDuration(battle: []const u8) !u32 {
    const master = try readU32(battle, 0);
    const header = try toOffset(battle_base, master, battle.len);
    if (header + 0x18 > battle.len) return error.BattlePointerOutside;
    // The recorded section-0 contract (test_battle_bin.py).
    if (battle[header + 4] != 3 or battle[header + 5] != 0x83) return error.BattleSectionChanged;
    const f_table = try toOffset(battle_base, try readU32(battle, header + 8 + 4 * 3), battle.len);
    const frame = try toOffset(battle_base, try readU32(battle, f_table + 5 * 4), battle.len);
    if (frame + 8 > battle.len) return error.BattlePointerOutside;
    if (battle[frame] != 2 or battle[frame + 1] != 1 or battle[frame + 2] != 1 or battle[frame + 3] != 0) {
        return error.BalloonBurstChanged;
    }
    var duration: u32 = 0;
    for (0..battle[frame]) |i| {
        const step = battle[frame + 5 + 2 * i];
        duration += if (step == 0) 256 else step;
    }
    return duration;
}

const ItemRecordView = struct {
    name: []const u8,
    price: u32,
    flags: u16,
    uses: u8,
    kind: u8,
    battle: u32,
};

/// One 36-byte item record via the id pointer table.
fn itemRecord(allocator: std.mem.Allocator, body: []const u8, layout: Layout, item_id: u32) !ItemRecordView {
    const pointer = try mword(body, layout.address(item_ptr_table) + 4 * item_id);
    const offset = try toOffset(main_base, pointer, body.len);
    const record_len: usize = if (layout.isJapanese()) 28 else 36;
    if (offset + record_len > body.len) return error.SourceShort;
    const record = body[offset .. offset + record_len];
    const price_off = itemPriceOffset(layout);
    const class_off = itemClassOffset(layout);
    const kind_off = itemKindOffset(layout);
    return .{
        .name = if (layout.isJapanese())
            try japanese_text.itemName(allocator, record[0..16])
        else
            try text.decodeText(allocator, record, 0),
        .price = try readU32(record, price_off),
        .flags = try readU16(record, class_off),
        .uses = record[kind_off],
        .kind = record[kind_off + 1],
        .battle = try readU32(record, class_off + 4),
    };
}

pub const Output = struct {
    rules: []const u8,
    provenance: []const u8,
};

const SourceRef = struct {
    path: []const u8,
    lba: u64,
    size: u64,
    sha256: *const [64]u8,

    fn from(file: ps1.SourceFile, pin: ps1.FilePin) SourceRef {
        return .{ .path = file.entry.path, .lba = file.entry.lba, .size = file.entry.size, .sha256 = pin.sha256 };
    }
};

const ShopSite = struct {
    script_offset: usize,
    context_offset: usize,
    stock_offset: usize,
    greeting_offset: usize,
};

const NamedItem = struct { id: u8, record_address: u32, price: u32, name: []const u8 };
const ItemDirectory = struct {
    table: u32,
    price_offset: u32,
    release: ps1.Id,

    fn from(exe: ps1.Executables) !ItemDirectory {
        const id = exe.profile.id;
        // Japan's purchase routine indexes this pointer at 0x800D7974
        // and reads the price from record+0x10 at 0x800D7988.
        if (id == .japan_1_1) {
            const pair = try toOffset(main_base, 0x800D7970, exe.main.body.len);
            return .{ .table = try @import("war_source.zig").address(exe.main.body, pair), .price_offset = 16, .release = id };
        }
        if (id == .japan_original) {
            return .{ .table = (try Layout.forRelease(id)).address(item_ptr_table), .price_offset = 16, .release = id };
        }
        return .{ .table = (try Layout.forRelease(id)).address(item_ptr_table), .price_offset = item_price_off, .release = id };
    }

    fn read(self: ItemDirectory, allocator: std.mem.Allocator, body: []const u8, id: u8) !NamedItem {
        return self.readMapped(allocator, body, id, null);
    }

    fn readMapped(self: ItemDirectory, allocator: std.mem.Allocator, body: []const u8, id: u8, map: ?*const text.Charmap) !NamedItem {
        const addr = try mword(body, self.table + 4 * @as(u32, id));
        const off = try toOffset(main_base, addr, body.len);
        const price = try readU32(body, off + self.price_offset);
        const field = body[off..][0..self.price_offset];
        const name = if (self.release.isJapanese())
            try japanese_text.itemName(allocator, field[0..16])
        else if (map) |c| try c.decodeGlyphs(allocator, std.mem.sliceTo(field, 0)) else try text.decodeText(allocator, field, 0);
        return .{ .id = id, .record_address = addr, .price = price, .name = name };
    }
};

pub fn namedItemForRelease(a: std.mem.Allocator, exe: ps1.Executables, id: u8) !NamedItem {
    if (id == 0 or id > item_ptr_last) return error.InvalidItemId;
    return (try ItemDirectory.from(exe)).read(a, exe.main.body, id);
}

pub fn mappedItemName(a: std.mem.Allocator, exe: ps1.Executables, id: u16, map: ?*const text.Charmap) ![]const u8 {
    if (id == 0 or id > item_ptr_last) return error.InvalidItemId;
    return (try (try ItemDirectory.from(exe)).readMapped(a, exe.main.body, @intCast(id), map)).name;
}

pub fn inspectItems(arena: std.mem.Allocator, exe: ps1.Executables) ![]const u8 {
    const dir = try ItemDirectory.from(exe);
    var rows: [item_ptr_last]NamedItem = undefined;
    for (&rows, 1..) |*row, id| row.* = try dir.read(arena, exe.main.body, @intCast(id));
    return zon.stringifyAlloc(arena, .{
        .schema = "suikoden-ps1-item-names/1",
        .release = exe.profile.id,
        .main_sha256 = exe.profile.main_sha256[0..],
        .item_table_address = dir.table,
        .price_field_offset = dir.price_offset,
        .items = &rows,
    });
}

const AppraisalFee = struct { check_address: u32, debit_address: u32, fee: u32 };
const ShopReport = struct {
    schema: []const u8 = "suikoden-ps1-shop-source/2",
    greeting: []const u8,
    release: ps1.Id,
    overlay: SourceRef,
    executable: SourceRef,
    site: ShopSite,
    item_table_address: u32,
    price_field_offset: u32,
    stock: [stock_ids.len]NamedItem,
    appraisal: AppraisalFee,
};

pub const DiscShop = struct {
    report: ShopReport,
    overlay: []u8,
    executable: []const u8,

    pub fn deinit(self: DiscShop, allocator: std.mem.Allocator) void {
        allocator.free(self.report.greeting);
        for (self.report.stock) |row| allocator.free(row.name);
        allocator.free(self.executable);
        allocator.free(self.overlay);
    }
};

pub fn readShop(io: std.Io, allocator: std.mem.Allocator, image: *disc.Image, entries: []const catalog.CatalogEntry) !DiscShop {
    const exe = try ps1.executables(io, allocator, image, entries);
    defer allocator.free(exe.boot.file);
    errdefer allocator.free(exe.main.file);
    const profile = exe.profile;
    const vb6_pin = ps1.vb6Pin(profile.id);
    const vb6 = try ps1.readPinned(io, allocator, image, entries, ps1.vb6_path, vb6_pin, profile.id);
    errdefer allocator.free(vb6.data);
    const body = exe.main.body;
    const site = try shopSite(vb6.data);
    const directory = try ItemDirectory.from(exe);
    var stock: [stock_ids.len]NamedItem = undefined;
    var named: usize = 0;
    errdefer for (stock[0..named]) |row| allocator.free(row.name);
    for (vb6.data[site.stock_offset..][0..stock.len], &stock) |id, *row| {
        row.* = try directory.read(allocator, body, id);
        named += 1;
    }
    const greeting_data = vb6.data[site.greeting_offset..];
    const greeting = if (profile.id.isJapanese())
        try japanese_text.decode(allocator, greeting_data, .little_endian_u16)
    else
        try text.decodeText(allocator, greeting_data, 0);
    errdefer allocator.free(greeting);
    return .{ .overlay = vb6.data, .executable = exe.main.file, .report = .{
        .release = profile.id,
        .overlay = SourceRef.from(vb6, vb6_pin),
        .executable = .{ .path = "MAIN.EXE", .lba = exe.main.lba, .size = exe.main.size, .sha256 = profile.main_sha256 },
        .site = site,
        .greeting = greeting,
        .item_table_address = directory.table,
        .price_field_offset = directory.price_offset,
        .stock = stock,
        .appraisal = try readAppraisalFee(body, profile.id),
    } };
}

pub fn compile(io: std.Io, allocator: std.mem.Allocator, image: *disc.Image, entries: []const catalog.CatalogEntry) !Output {
    const input = try readShop(io, allocator, image, entries);
    defer input.deinit(allocator);
    const layout = try Layout.forRelease(input.report.release);
    const entry = try catalog.findEntry(entries, battle_path);
    const valid_battle_size = entry.size == battle_size or
        (text.active_pal_translation == .german and entry.size == 92160) or
        (text.active_pal_translation == .italian and entry.size == 92158);
    if (!valid_battle_size) return error.SourceSizeMismatch;
    const battle: ps1.SourceFile = .{ .entry = entry, .data = try image.extract(io, allocator, entry.lba, entry.size) };
    defer allocator.free(battle.data);
    return compileFromSources(allocator, input, battle, layout);
}

pub const Shop = struct {
    greeting: []const u8,
    medicine: ItemRecordView,
    medicine_addr: u32,
    field_effect: u32,
};

/// The VB6 side: room 9's shop service script, stock table and greeting.
fn shopSite(vb6: []const u8) !ShopSite {
    const root = try pointerAt(vb6, 0);
    const rooms = try pointerAt(vb6, root + 8);
    const room_offset = rooms + shop_room * 16;
    if (room_offset + 8 > vb6.len) return error.SourceShort;
    const entity_count = vb6[room_offset + 4];
    if (entity_count <= shop_entity) return error.SourceShort;
    const entities = try pointerAt(vb6, room_offset);
    const entity = entities + shop_entity * entity_stride;
    if (entity + entity_stride > vb6.len) return error.SourceShort;
    const script = try pointerAt(vb6, entity + 0x14);
    if (script + shop_script_bytes.len > vb6.len) return error.SourceShort;
    if (!std.mem.eql(u8, vb6[script .. script + shop_script_bytes.len], &shop_script_bytes)) return error.ShopServiceChanged;

    const arguments = try pointerAt(vb6, root + 16);
    const context = try pointerAt(vb6, arguments + 12);
    const stock = try pointerAt(vb6, context);
    if (vb6.len - stock <= stock_ids.len) return error.SourceShort;
    if (!std.mem.eql(u8, vb6[stock..][0..stock_ids.len], &stock_ids) or vb6[stock + stock_ids.len] != 0) return error.ShopStockChanged;
    return .{
        .script_offset = script,
        .context_offset = context,
        .stock_offset = stock,
        .greeting_offset = try pointerAt(vb6, context + 4),
    };
}

fn pointerAt(data: []const u8, offset: usize) !usize {
    return ps1_reader.pointer(data, offset, 0x80010000);
}

fn compileFromSources(allocator: std.mem.Allocator, input: DiscShop, battle: ps1.SourceFile, layout: Layout) !Output {
    const body = input.executable[main_header..];
    // The medicine record anchors the shop's field-item effect.
    const medicine = try itemRecord(allocator, body, layout, input.report.stock[0].id);
    const medicine_handler = try mword(body, layout.address(handler_table) + 4 * @as(u32, medicine.kind));
    if (medicine.flags & 12 != 12 or medicine_handler != layout.address(consumable_pins[0].field_effect) or
        try mword(body, medicine_handler + 0x3C) != 0x24420064)
    {
        return error.UnsupportedFieldItemEffect;
    }
    const shop = Shop{
        .greeting = input.report.greeting,
        .medicine = medicine,
        .medicine_addr = input.report.stock[0].record_address,
        .field_effect = medicine_handler,
    };

    const records = try itemRecordsFor(allocator, body, layout);
    const bindings = try runeBindings(allocator, body, layout);
    const burst_duration = try balloonBurstDuration(battle.data);

    // The consumable battle effects (particles as exact dyadics).
    var consumables: std.ArrayList(Consumable) = .empty;
    var consumable_proofs: std.ArrayList(ConsumableProof) = .empty;
    inline for (consumable_pins) |pin| {
        const record = try itemRecord(allocator, body, layout, pin.item_id);
        const handler = try mword(body, layout.address(handler_table) + 4 * @as(u32, record.kind));
        if (record.flags & 12 != 12 or handler != layout.address(pin.field_effect)) return error.UnsupportedItemDescriptor;
        if (record.battle != layout.address(pin.battle_callback)) return error.ItemCallbackChanged;
        try consumables.append(allocator, .{
            .id = pin.stable_id,
            .name = record.name,
            .price = record.price,
            .uses = record.uses,
            .heal_hp = pin.heal_hp,
            .cure = pin.cure,
            .battle = try battleUse(allocator, body, layout, pin.item_id, burst_duration),
        });
        try consumable_proofs.append(allocator, .{
            .id = pin.stable_id,
            .item_id = pin.item_id,
            .record = try mword(body, layout.address(item_ptr_table) + 4 * @as(u32, pin.item_id)),
            .field_effect = handler,
            .battle_callback = record.battle,
        });
    }

    // Dragon seal incense: the whole record is pinned.
    const dragon = try itemRecord(allocator, body, layout, dragon_item_id);
    const want_dragon_name = if (layout.isJapanese()) "竜印こうろ" else dragon_name;
    const dragon_name_ok = if (text.active_pal_translation != null) dragon.name.len > 0 else std.mem.eql(u8, dragon.name, want_dragon_name);
    if (!dragon_name_ok or dragon.price != dragon_price or
        dragon.flags != dragon_flags or dragon.uses != dragon_uses or dragon.kind != dragon_kind or
        dragon.battle != layout.address(dragon_callback)) return error.DragonRecordChanged;
    if (layout != .japan_original) {
        inline for (dragon_lifecycle_words) |pin| {
            const got = try mword(body, layout.address(pin.addr));
            const expected = pin.expected(layout);
            const relocated_help = text.active_pal_translation != null and pin.addr == 0x800D1268 and (got & 0xFFFF0000) == (expected & 0xFFFF0000);
            if (got != expected and !relocated_help) return error.DragonLifecycleChanged;
        }
    }
    const dragon_commands = try scriptAt(allocator, body, try toOffset(main_base, layout.address(dragon_recipient), body.len));
    try expectScript(dragon_commands, &dragon_script_pinned);
    const dragon_help_off = try toOffset(main_base, layout.address(dragon_help_addr), body.len);
    const dragon_help_text = if (layout.isJapanese())
        try japanese_text.decode(allocator, body[dragon_help_off..], .little_endian_u16)
    else
        try text.decodeText(allocator, body, dragon_help_off);
    const want_help = if (layout.isJapanese()) "せんとう中でしか使えない" else "only during battles";
    if (text.active_pal_translation == null and std.mem.indexOf(u8, dragon_help_text, want_help) == null) return error.DragonHelpChanged;

    const reusable = Reusable{
        .id = "dragon_seal_incense",
        .name = dragon.name,
        .price = dragon.price,
        .uses = dragon.uses,
        .heal_hp = 50,
        .cure = null,
        .field_usable = false,
        .battle = try battleUse(allocator, body, layout, dragon_item_id, burst_duration),
    };

    // Sacrificial Buddha: record pins, lifecycle pins, recipient script.
    const buddha = try itemRecord(allocator, body, layout, buddha_item_id);
    const want_buddha_name = if (layout.isJapanese()) "身代わり地ぞう" else buddha_name;
    const buddha_name_ok = if (text.active_pal_translation != null) buddha.name.len > 0 else std.mem.eql(u8, buddha.name, want_buddha_name);
    if (!buddha_name_ok or buddha.price != buddha_price or
        buddha.flags != buddha_flags or buddha.uses != buddha_uses or buddha.kind != buddha_kind or
        buddha.battle != buddha_callback) return error.BuddhaRecordChanged;
    if (layout != .japan_original) {
        inline for (buddha_words) |pin| {
            if (try mword(body, layout.address(pin.addr)) != pin.expected(layout)) return error.BuddhaLifecycleChanged;
        }
    } else {
        if (try mword(body, 0x800F884C) != 0x3C020003 or try mword(body, 0x800F8850) != 0x34422000 or
            try mword(body, 0x800F8858) != 0x3402003C or
            try mword(body, layout.address(0x8016BB88)) != 0x800F8750 or
            try mword(body, layout.address(0x8016BB8C)) != 0x800F88B4) return error.BuddhaLifecycleChanged;
    }
    const recipient = try scriptAt(allocator, body, try toOffset(main_base, layout.address(buddha_recipient), body.len));
    try expectScript(recipient, &buddha_script_pinned);
    const buddha_help_off = try toOffset(main_base, layout.address(buddha_help_addr), body.len);
    const buddha_help_decoded = if (layout.isJapanese())
        try japanese_text.decode(allocator, body[buddha_help_off..], .little_endian_u16)
    else
        try text.decodeText(allocator, body, buddha_help_off);
    if (text.active_pal_translation == null and std.mem.indexOf(u8, buddha_help_decoded, want_help) == null) return error.BuddhaHelpChanged;

    // The timers are measured from script installation (age 0).
    const birth: u32 = @intCast(15 + 1);
    const move_start = birth + 2;
    const timer: u32 = (try mword(body, layout.address(0x800F3280))) & 0xFFFF;
    const fade_start = birth + timer + 2;
    const white_end = fade_start + (255 - 128 + 3) / 4 - 1;
    const pending = white_end + 3;
    const revival = Revival{
        .id = "sacrificial_buddha",
        .name = buddha.name,
        .price = 5000,
        .hp_divisor = 2,
        .clone_birth = birth,
        .clone_motion_start = move_start,
        .clone_motion_stop = fade_start - 1,
        .clone_release = white_end + 1,
        .white_start = fade_start,
        .white_end = white_end,
        .pending_delay = pending,
        .impact_delay = pending + 1,
        .recovery_start = pending + 1,
        .release_delay = pending + 1 + 10,
        .particle_tint = .{ 128, 0, 0 },
        .particle_plane_z = 0,
        .particles = try buddhaParticles(allocator, body, layout, timer),
    };

    const appraisals = try appraisalRows(allocator, body, layout, records, input.report.appraisal.fee);
    const goods = try goodsRows(allocator, body, layout, records, bindings, appraisals.rows);

    // The fourth stock id (143) is the counter rune's crystal.
    var counter_crystal_id: []const u8 = "";
    for (bindings) |binding| {
        if (binding.crystal == stock_ids[3]) counter_crystal_id = binding.id;
    }
    if (counter_crystal_id.len == 0) return error.ShopStockChanged;

    const stock = [_][]const u8{
        consumables.items[0].id, // 25 -> medicine
        consumables.items[3].id, // 72 -> mega_medicine
        consumables.items[2].id, // 71 -> needle
        counter_crystal_id, // 143 -> counter crystal
    };

    const rules = try emitRules(allocator, .{
        .shop = shop,
        .appraisals = appraisals.rows,
        .consumables = consumables.items,
        .reusable = reusable,
        .revival = revival,
        .goods = goods,
        .equipment = appraisals.equipment,
        .stock = &stock,
    });
    const provenance = try emitProvenance(allocator, .{
        .layout = layout,
        .report = input.report,
        .battle = battle,
        .shop = shop,
        .body = body,
        .bindings = bindings,
        .consumable_proofs = consumable_proofs.items,
        .revival = revival,
        .appraisals = appraisals,
        .dragon_addr = try mword(body, layout.address(item_ptr_table) + 4 * dragon_item_id),
    });
    return .{ .rules = rules, .provenance = provenance };
}

const dragon_script_pinned = dragon_script;
const buddha_script_pinned = buddha_script;
const dragon_help_addr: u32 = 0x8016AB28;
const buddha_help_addr: u32 = 0x8016AB28;
const buddha_help_text = "only during battles";

const Battle = struct {
    pending_delay: u32,
    impact_delay: u32,
    release_delay: u32,
    particle_tint: [3]u32,
    particles: Particles,
    targeting: ?[]const u8 = null,
    reset_pose: ?bool = null,
};

const Particles = union(enum) {
    none,
    triple: []const []const [3]i64,
    single: []const [2]i64,
};

/// `battle_use`: the shared battle item effect timing and particles.
fn battleUse(allocator: std.mem.Allocator, body: []const u8, layout: Layout, item_id: u8, burst_duration: u32) !Battle {
    if (layout != .japan_original) {
        inline for (shared_lifecycle_words) |pin| {
            if (try mword(body, layout.address(pin.addr)) != pin.expected(layout)) return error.ItemLifecycleChanged;
        }
    }
    if (item_id == 25 or item_id == 72 or item_id == 80) {
        const count: usize = switch (item_id) {
            25 => 4,
            72 => 8,
            else => 2,
        };
        const vector_addr: u32 = switch (count) {
            4 => layout.address(0x8016C338),
            8 => layout.address(0x8016C350),
            else => layout.address(0x8016C380),
        };
        const vectors_offset = try toOffset(main_base, vector_addr, body.len);
        if (vectors_offset + 2 * (count * 3) > body.len) return error.SourceShort;
        var vectors: [8][3]i32 = undefined;
        for (0..count) |i| {
            for (0..3) |j| {
                vectors[i][j] = std.mem.readInt(i16, body[vectors_offset + 2 * (3 * i + j) ..][0..2], .little);
            }
        }
        const rows = try allocator.alloc([]const [3]i64, 29);
        for (rows, 1..) |*row, tick| {
            const particles = try allocator.alloc([3]i64, count);
            for (particles, 0..) |*coords, i| {
                for (0..3) |j| {
                    // Python int() truncates toward zero; the numerators
                    // stay exact integers and print as dyadics.
                    const velocity: i64 = @divTrunc(@as(i64, vectors[i][j]) * 4096, 30);
                    const acceleration: i64 = @divTrunc(-velocity * 30, 435);
                    const tri: i64 = @divExact(@as(i64, @intCast(tick)) * (@as(i64, @intCast(tick)) - 1), 2);
                    coords[j] = velocity * @as(i64, @intCast(tick)) + acceleration * tri;
                }
            }
            row.* = particles;
        }
        return .{
            .pending_delay = 31,
            .impact_delay = 32,
            .release_delay = if (item_id == 80) 65 else 64,
            .particle_tint = .{ 64, 128, 0 },
            .particles = .{ .triple = rows },
            .targeting = if (item_id == 80) "party" else null,
            .reset_pose = if (item_id == 80) false else null,
        };
    }
    if (item_id == 26) {
        const rows = try allocator.alloc([2]i64, 29);
        for (rows, 1..) |*row, t| {
            row.* = .{ 0, -512 * @as(i64, @intCast(t)) * (@as(i64, @intCast(t)) - 1) };
        }
        return .{
            .pending_delay = 31,
            .impact_delay = 31,
            .release_delay = 33,
            .particle_tint = .{ 32, 64, 96 },
            .particles = .{ .single = rows },
        };
    }
    // item 71: the balloon graphic's non-looping burst.
    return .{
        .pending_delay = burst_duration + 2,
        .impact_delay = burst_duration + 2,
        .release_delay = burst_duration + 4,
        .particle_tint = .{ 128, 128, 128 },
        .particles = .none,
    };
}

/// The Buddha's expanding ring: Q12 radius decay, 32 angular steps,
/// 4 clones, absolute Z0.
fn buddhaParticles(allocator: std.mem.Allocator, body: []const u8, layout: Layout, timer: u32) ![]const [4][2]i64 {
    const rows = try allocator.alloc([4][2]i64, timer - 1);
    var radius: i64 = 0x32000;
    for (rows, 1..) |*row, age| {
        const remaining: i64 = @intCast(timer - age);
        radius -= @divTrunc(radius, remaining);
        const units: i64 = radius >> 12;
        for (0..4) |i| {
            const slot: u32 = @intCast((@as(u32, @intCast(age)) + 8 * @as(u32, @intCast(i))) % 32);
            row[i] = .{
                units * @as(i64, try effectSine(body, layout, slot * 128 + 1024)),
                units * @as(i64, try effectSine(body, layout, slot * 128)),
            };
        }
    }
    return rows;
}

const Consumable = struct {
    id: []const u8,
    name: []const u8,
    price: u32,
    uses: u8,
    heal_hp: u32,
    cure: ?[]const u8,
    battle: Battle,
};

const ConsumableProof = struct {
    id: []const u8,
    item_id: u8,
    record: u32,
    field_effect: u32,
    battle_callback: u32,
};

const Reusable = struct {
    id: []const u8,
    name: []const u8,
    price: u32,
    uses: u8,
    heal_hp: u32,
    cure: ?[]const u8,
    field_usable: bool,
    battle: Battle,
};

const Revival = struct {
    id: []const u8,
    name: []const u8,
    price: u32,
    hp_divisor: u32,
    clone_birth: u32,
    clone_motion_start: u32,
    clone_motion_stop: u32,
    clone_release: u32,
    white_start: u32,
    white_end: u32,
    pending_delay: u32,
    impact_delay: u32,
    recovery_start: u32,
    release_delay: u32,
    particle_tint: [3]u32,
    particle_plane_z: u32,
    particles: []const [4][2]i64,
};

const GoodsRow = struct { id: []const u8, name: []const u8, price: u32, uses: u8 };

const AppraisalRow = struct { id: []const u8, name: []const u8, price: u32, fee: u32 };
const AppraisalProof = struct { id: []const u8, native_id: u16, descriptor: u32, unidentified_name: []const u8 };

const Appraisals = struct {
    rows: []AppraisalRow,
    proofs: []AppraisalProof,
    equipment: []GoodsRow,
};

pub fn readAppraisalFee(body: []const u8, release: ps1.Id) !AppraisalFee {
    const japanese = release.isJapanese();
    const check: u32 = switch (release) {
        .japan_1_1 => 0x800E104C,
        .japan_original => 0x800E0A1C,
        else => (try Layout.forRelease(release)).address(0x800DBBF4),
    };
    const debit: u32 = switch (release) {
        .japan_1_1 => 0x800E10B0,
        .japan_original => 0x800E0A7C,
        else => (try Layout.forRelease(release)).address(appraisal_fee_word),
    };
    // Both paths test affordability, load the party balance, subtract the fee,
    // and store to the same field. The Japanese code uses field +0x90 (v1 in 1.1, v0 in 1.0).
    const fee_word = try mword(body, debit);
    const load = try mword(body, debit - @as(u32, if (japanese) 16 else 8));
    const store = try mword(body, debit + 4);
    if (release == .japan_original) {
        if (load != 0x8C620090 or fee_word != 0x2442FE0C or store != 0xAC620090) return error.AppraisalFeeChanged;
    } else if (japanese) {
        if (load != 0x8C430090 or fee_word != 0x2463FE0C or store != 0xAC430090) return error.AppraisalFeeChanged;
    } else if (load != 0x8C62004C or fee_word != 0x2442FE0C or store != 0xAC62004C) return error.AppraisalFeeChanged;
    const fee: u32 = 0x10000 - (fee_word & 0xFFFF);
    if (try mword(body, check) != (0x28420000 | fee)) return error.AppraisalFeeChanged;
    return .{ .check_address = check, .debit_address = debit, .fee = fee };
}

fn appraisalRows(allocator: std.mem.Allocator, body: []const u8, layout: Layout, records: []const ItemRecord, fee: u32) !Appraisals {
    var rows: std.ArrayList(AppraisalRow) = .empty;
    var proofs: std.ArrayList(AppraisalProof) = .empty;
    const class_off = itemClassOffset(layout);
    for (records) |record| {
        const flags = try mhalf(body, record.addr + class_off);
        const band = flags & 0x7000;
        if (band == 0) continue;
        if (band != 0x1000 and band != 0x2000 and band != 0x4000) return error.UnsupportedItemFlags;
        var label: u32 = 0;
        inline for (appraisal_labels) |candidate| {
            if (candidate.band == band) label = layout.address(candidate.label);
        }
        const name = record.name;
        const id = try stableIdFor(allocator, layout, record.id, name);
        const label_off = try toOffset(main_base, label, body.len);
        const unidentified_name = if (layout.isJapanese())
            try japanese_text.decode(allocator, body[label_off..], .little_endian_u16)
        else
            try text.decodeText(allocator, body, label_off);
        try rows.append(allocator, .{
            .id = id,
            .name = name,
            .price = record.price,
            .fee = fee,
        });
        try proofs.append(allocator, .{
            .id = id,
            .native_id = record.id,
            .descriptor = record.addr,
            .unidentified_name = unidentified_name,
        });
    }
    return .{
        .rows = try rows.toOwnedSlice(allocator),
        .proofs = try proofs.toOwnedSlice(allocator),
        .equipment = try equipmentGoods(allocator, body, layout, records),
    };
}

fn equipmentGoods(allocator: std.mem.Allocator, body: []const u8, layout: Layout, records: []const ItemRecord) ![]GoodsRow {
    var out: std.ArrayList(GoodsRow) = .empty;
    const class_off = itemClassOffset(layout);
    for (records) |record| {
        const flags = try mhalf(body, record.addr + class_off);
        if (flags & 0x80 == 0) continue;
        try out.append(allocator, .{
            .id = try stableIdFor(allocator, layout, record.id, record.name),
            .name = record.name,
            .price = record.price,
            .uses = 0,
        });
    }
    return out.toOwnedSlice(allocator);
}

fn goodsRows(allocator: std.mem.Allocator, body: []const u8, layout: Layout, records: []const ItemRecord, bindings: []const RuneBinding, decorations: []const AppraisalRow) ![]GoodsRow {
    var out: std.ArrayList(GoodsRow) = .empty;
    const class_off = itemClassOffset(layout);
    for (bindings) |binding| {
        try out.append(allocator, .{ .id = binding.id, .name = binding.name, .price = binding.price, .uses = 0 });
    }
    for (decorations) |row| {
        try out.append(allocator, .{ .id = row.id, .name = row.name, .price = row.price, .uses = 0 });
    }
    for (trade_good_ids) |item_id| {
        const record = records[item_id - 1];
        const flags = try mhalf(body, record.addr + class_off);
        if (flags != 0 or record.price <= 0) return error.UnexpectedTradeGood;
        try out.append(allocator, .{
            .id = try stableIdFor(allocator, layout, record.id, record.name),
            .name = record.name,
            .price = record.price,
            .uses = 0,
        });
    }
    return out.toOwnedSlice(allocator);
}

fn hexAddress(allocator: std.mem.Allocator, address: u32) ![]const u8 {
    return std.fmt.allocPrint(allocator, "0x{x}", .{address});
}

const TargetingTag = enum { single, party };
const ZonBattle = struct {
    targeting: TargetingTag = .single,
    reset_pose: bool = true,
    pending_delay: u32,
    impact_delay: u32,
    release_delay: u32,
    particle_tint: [3]u32,
    particles: []const []const [3]f64,
};

fn buildZonBattle(allocator: std.mem.Allocator, battle: Battle) !ZonBattle {
    const particles: []const []const [3]f64 = switch (battle.particles) {
        .none => &.{},
        .triple => |rows| blk: {
            const out_rows = try allocator.alloc([]const [3]f64, rows.len);
            for (rows, out_rows) |row, *dst_row| {
                const pts = try allocator.alloc([3]f64, row.len);
                for (row, pts) |coords, *dst_pt| {
                    dst_pt.* = .{
                        @as(f64, @floatFromInt(coords[0])) / 4096.0,
                        @as(f64, @floatFromInt(coords[1])) / 4096.0,
                        @as(f64, @floatFromInt(coords[2])) / 4096.0,
                    };
                }
                dst_row.* = pts;
            }
            break :blk out_rows;
        },
        .single => |rows| blk: {
            const out_rows = try allocator.alloc([]const [3]f64, rows.len);
            for (rows, out_rows) |row, *dst_row| {
                const pts = try allocator.alloc([3]f64, 1);
                pts[0] = .{
                    @floatFromInt(row[0]),
                    @floatFromInt(row[0]),
                    @as(f64, @floatFromInt(row[1])) / 8192.0,
                };
                dst_row.* = pts;
            }
            break :blk out_rows;
        },
    };
    const targeting: TargetingTag = if (battle.targeting) |t|
        std.meta.stringToEnum(TargetingTag, t) orelse return error.ItemCallbackChanged
    else
        .single;
    return .{
        .targeting = targeting,
        .reset_pose = battle.reset_pose orelse true,
        .pending_delay = battle.pending_delay,
        .impact_delay = battle.impact_delay,
        .release_delay = battle.release_delay,
        .particle_tint = battle.particle_tint,
        .particles = particles,
    };
}

const ZonRevival = struct {
    id: []const u8,
    name: []const u8,
    price: u32,
    hp_divisor: u32,
    clone_birth: u32,
    clone_motion_start: u32,
    clone_motion_stop: u32,
    clone_release: u32,
    white_start: u32,
    white_end: u32,
    pending_delay: u32,
    impact_delay: u32,
    recovery_start: u32,
    release_delay: u32,
    particle_tint: [3]u32,
    particle_plane_z: u32,
    particles: []const [4][2]f64,
};

fn buildZonRevival(allocator: std.mem.Allocator, revival: Revival) !ZonRevival {
    const pts = try allocator.alloc([4][2]f64, revival.particles.len);
    for (revival.particles, pts) |row, *dst| {
        for (row, dst) |coords, *pt| {
            pt.* = .{
                @as(f64, @floatFromInt(coords[0])) / 4096.0,
                @as(f64, @floatFromInt(coords[1])) / 4096.0,
            };
        }
    }
    return .{
        .id = revival.id,
        .name = revival.name,
        .price = revival.price,
        .hp_divisor = revival.hp_divisor,
        .clone_birth = revival.clone_birth,
        .clone_motion_start = revival.clone_motion_start,
        .clone_motion_stop = revival.clone_motion_stop,
        .clone_release = revival.clone_release,
        .white_start = revival.white_start,
        .white_end = revival.white_end,
        .pending_delay = revival.pending_delay,
        .impact_delay = revival.impact_delay,
        .recovery_start = revival.recovery_start,
        .release_delay = revival.release_delay,
        .particle_tint = revival.particle_tint,
        .particle_plane_z = revival.particle_plane_z,
        .particles = pts,
    };
}

const RulesView = struct {
    shop: Shop,
    appraisals: []AppraisalRow,
    consumables: []Consumable,
    reusable: Reusable,
    revival: Revival,
    goods: []GoodsRow,
    equipment: []GoodsRow,
    stock: []const []const u8,
};

fn itemIdTag(slug: []const u8) !item_ids.Id {
    return std.meta.stringToEnum(item_ids.Id, slug) orelse return error.ShopStockChanged;
}

const CureTag = enum { poison, balloon };
fn cureTag(slug: ?[]const u8) !?CureTag {
    const s = slug orelse return null;
    return std.meta.stringToEnum(CureTag, s) orelse return error.ItemCallbackChanged;
}

fn emitRules(allocator: std.mem.Allocator, view: RulesView) ![]const u8 {
    const ZonAppraisal = struct { id: item_ids.Id, name: []const u8, price: u32, fee: u32 };
    const ZonGood = struct { id: item_ids.Id, name: []const u8, price: u32, uses: u8 };
    const ZonConsumable = struct {
        id: item_ids.Id,
        name: []const u8,
        price: u32,
        uses: u8,
        heal_hp: u32,
        cure: ?CureTag,
        battle: ZonBattle,
    };
    const ZonReusable = struct {
        id: item_ids.Id,
        name: []const u8,
        price: u32,
        uses: u8,
        heal_hp: u32,
        cure: ?CureTag,
        field_usable: bool,
        battle: ZonBattle,
    };
    const appraisals_out = try allocator.alloc(ZonAppraisal, view.appraisals.len);
    for (view.appraisals, appraisals_out) |row, *dst| {
        dst.* = .{ .id = try itemIdTag(row.id), .name = row.name, .price = row.price, .fee = row.fee };
    }
    const consumables_out = try allocator.alloc(ZonConsumable, view.consumables.len);
    for (view.consumables, consumables_out) |row, *dst| {
        dst.* = .{
            .id = try itemIdTag(row.id),
            .name = row.name,
            .price = row.price,
            .uses = row.uses,
            .heal_hp = row.heal_hp,
            .cure = try cureTag(row.cure),
            .battle = try buildZonBattle(allocator, row.battle),
        };
    }
    const reusables = [_]ZonReusable{.{
        .id = try itemIdTag(view.reusable.id),
        .name = view.reusable.name,
        .price = view.reusable.price,
        .uses = view.reusable.uses,
        .heal_hp = view.reusable.heal_hp,
        .cure = try cureTag(view.reusable.cure),
        .field_usable = view.reusable.field_usable,
        .battle = try buildZonBattle(allocator, view.reusable.battle),
    }};
    const goods_out = try allocator.alloc(ZonGood, view.goods.len);
    for (view.goods, goods_out) |row, *dst| {
        dst.* = .{ .id = try itemIdTag(row.id), .name = row.name, .price = row.price, .uses = row.uses };
    }
    const equip_out = try allocator.alloc(ZonGood, view.equipment.len);
    for (view.equipment, equip_out) |row, *dst| {
        dst.* = .{ .id = try itemIdTag(row.id), .name = row.name, .price = row.price, .uses = row.uses };
    }
    const stock_out = try allocator.alloc(item_ids.Id, view.stock.len);
    for (view.stock, stock_out) |slug, *dst| {
        dst.* = try itemIdTag(slug);
    }
    var rev = try buildZonRevival(allocator, view.revival);
    const ZonRevivalTyped = struct {
        id: item_ids.Id,
        name: []const u8,
        price: u32,
        hp_divisor: u32,
        clone_birth: u32,
        clone_motion_start: u32,
        clone_motion_stop: u32,
        clone_release: u32,
        white_start: u32,
        white_end: u32,
        pending_delay: u32,
        impact_delay: u32,
        recovery_start: u32,
        release_delay: u32,
        particle_tint: [3]u32,
        particle_plane_z: u32,
        particles: []const [4][2]f64,
    };
    const rev_typed = ZonRevivalTyped{
        .id = try itemIdTag(rev.id),
        .name = rev.name,
        .price = rev.price,
        .hp_divisor = rev.hp_divisor,
        .clone_birth = rev.clone_birth,
        .clone_motion_start = rev.clone_motion_start,
        .clone_motion_stop = rev.clone_motion_stop,
        .clone_release = rev.clone_release,
        .white_start = rev.white_start,
        .white_end = rev.white_end,
        .pending_delay = rev.pending_delay,
        .impact_delay = rev.impact_delay,
        .recovery_start = rev.recovery_start,
        .release_delay = rev.release_delay,
        .particle_tint = rev.particle_tint,
        .particle_plane_z = rev.particle_plane_z,
        .particles = rev.particles,
    };
    _ = &rev;
    return zon.stringifyAlloc(allocator, .{
        .schema = "suikoden-items/7",
        .appraisals = appraisals_out,
        .room = "vb6_shop",
        .npc = "shopkeeper",
        .greeting = view.shop.greeting,
        .medicine = .{
            .name = view.shop.medicine.name,
            .price = view.shop.medicine.price,
            .uses = view.shop.medicine.uses,
            .heal_hp = @as(u32, 100),
        },
        .consumables = consumables_out,
        .battle_reusables = &reusables,
        .automatic_revival = rev_typed,
        .goods = goods_out,
        .equipment_goods = equip_out,
        .stock = stock_out,
    });
}

const ProvenanceView = struct {
    layout: Layout,
    report: ShopReport,
    battle: ps1.SourceFile,
    shop: Shop,
    body: []const u8,
    bindings: []const RuneBinding,
    consumable_proofs: []ConsumableProof,
    revival: Revival,
    appraisals: Appraisals,
    dragon_addr: u32,
};

fn emitProvenance(allocator: std.mem.Allocator, view: ProvenanceView) ![]const u8 {
    const layout = view.layout;
    const SourceRow = struct {
        file: []const u8,
        lba: u64,
        size: u64,
        sha256: ?[]const u8 = null,
        image_sha256: ?[]const u8 = null,
        parser: ?[]const u8 = null,
    };
    const ProofRow = struct {
        id: []const u8,
        item_id: u16,
        record: []const u8,
        field_effect: []const u8,
        battle_callback: []const u8,
    };
    const AppraisalProofOut = struct {
        id: []const u8,
        native_id: u16,
        descriptor: []const u8,
        unidentified_name: []const u8,
    };
    const proofs_out = try allocator.alloc(ProofRow, view.consumable_proofs.len);
    for (view.consumable_proofs, proofs_out) |p, *dst| {
        dst.* = .{
            .id = p.id,
            .item_id = p.item_id,
            .record = try hexAddress(allocator, p.record),
            .field_effect = try hexAddress(allocator, p.field_effect),
            .battle_callback = try hexAddress(allocator, p.battle_callback),
        };
    }
    const app_out = try allocator.alloc(AppraisalProofOut, view.appraisals.proofs.len);
    for (view.appraisals.proofs, app_out) |p, *dst| {
        dst.* = .{
            .id = p.id,
            .native_id = p.native_id,
            .descriptor = try hexAddress(allocator, p.descriptor),
            .unidentified_name = p.unidentified_name,
        };
    }
    var words_out: [buddha_words.len]struct { addr: []const u8, word: []const u8 } = undefined;
    inline for (buddha_words, 0..) |pin, index| {
        const addr = layout.address(pin.addr);
        words_out[index] = .{ .addr = try hexAddress(allocator, addr), .word = try hexAddress(allocator, try mword(view.body, addr)) };
    }
    const body_sha256 = catalog.sha256Hex(view.body);
    const battle_sha256 = if (layout == .north_america_1_1) null else catalog.sha256Hex(view.battle.data);
    const sources = [_]SourceRow{
        .{ .file = view.report.overlay.path, .lba = view.report.overlay.lba, .size = view.report.overlay.size, .sha256 = view.report.overlay.sha256 },
        .{ .file = view.report.executable.path, .lba = view.report.executable.lba, .size = view.report.executable.size, .sha256 = if (layout == .north_america_1_1) null else view.report.executable.sha256, .image_sha256 = &body_sha256, .parser = "PS-X EXE header stripped; native items compiler" },
        .{ .file = view.battle.entry.path, .lba = view.battle.entry.lba, .size = view.battle.entry.size, .sha256 = if (battle_sha256) |*digest| digest else null, .parser = "section0 f-record5; ten-update non-looping balloon burst" },
    };
    return zon.stringifyAlloc(allocator, .{
        .schema = "suikoden-items-provenance/1",
        .sources = &sources,
        .exporter = "native zig items compiler",
        .shop_script_offset = view.report.site.script_offset,
        .context_offset = view.report.site.context_offset,
        .stock_offset = view.report.site.stock_offset,
        .stock_item_ids = stock_ids,
        .medicine_id = stock_ids[0],
        .medicine_record = try hexAddress(allocator, view.shop.medicine_addr),
        .field_effect = try hexAddress(allocator, view.shop.field_effect),
        .greeting_offset = view.report.site.greeting_offset,
        .consumables = proofs_out,
        .battle_reusables = .{
            .item_id = dragon_item_id,
            .record = try hexAddress(allocator, view.dragon_addr),
            .field_effect = try layout.cite(allocator, "0x{X}", &.{0x800D1244}),
            .battle_callback = try hexAddress(allocator, layout.address(dragon_callback)),
            .recipient = try layout.cite(allocator, "0x{X}", &.{dragon_recipient}),
            .help = try layout.cite(allocator, "0x{X}", &.{dragon_help_addr}),
            .particle_vectors = try layout.cite(allocator, "0x{X}", &.{0x8016C380}),
            .shared_helper = try layout.cite(allocator, "0x{X}", &.{0x800F215C}),
            .consumption = try layout.cite(allocator, "zero-use count skips decrement/removal at 0x{X}", &.{0x800F5270}),
        },
        .rune_crystals = view.bindings,
        .automatic_revival = .{
            .profile = try buildZonRevival(allocator, view.revival),
            .proof = .{
                .item_id = buddha_item_id,
                .record = try hexAddress(allocator, try mword(view.body, layout.address(item_ptr_table) + 4 * buddha_item_id)),
                .descriptor_quantity = 1,
                .consumption = "first matching inventory slot is removed whole; not manual use",
                .knockout = try layout.cite(allocator, "0x{X}; battle mode 4, HP 0 and actor lock clear", &.{0x800E2C90}),
                .driver = try layout.cite(allocator, "0x{X}; actor script/callback precedes KO installation", &.{0x800E09BC}),
                .recipient = try layout.cite(allocator, "0x{X}", &.{buddha_recipient}),
                .helpers = try addressList(allocator, layout, &.{ 0x800F3170, 0x800F1DA4, 0x800F1FCC, 0x800F32D4 }),
                .trajectory = try layout.cite(allocator, "0x{X}; Q12 radius, 32 angular steps, 4 clones, absolute Z 0", &.{0x800F198C}),
                .clone_pose = try layout.cite(allocator, "0x{X}/0x{X}; first pose of selected down animation 3, held without animation updates", &.{ 0x800E1E3C, 0x800E2044 }),
                .sine_table = try layout.cite(allocator, "0x{X}; consumers 0x{X}/0x{X}", &.{ sine_table, 0x80150810, 0x801508EC }),
                .status = "Buddha branch skips ordinary class 0..8 clearing and inactive flags",
                .hp = try layout.cite(allocator, "0x{X}; pending half-maxHP recovery respects protection", &.{0x800E1654}),
                .sound = 2068,
                .words = &words_out,
            },
            .runtime = "per-member KO lifecycle and source-world clone composition",
        },
        .battle_effects = .{
            .particles = try layout.cite(allocator, "MAIN: 0x{X}/0x{X}; integrator 0x{X}; healer 0x{X}; cure 0x{X}", &.{ 0x8016C338, 0x8016C350, 0x800F1AF8, 0x800F215C, 0x800F2838 }),
            .clocks = try layout.cite(allocator, "MAIN: 0x{X}/0x{X}/0x{X}/0x{X}/0x{X}/0x{X}", &.{ 0x800F24E0, 0x800F26CC, 0x800F297C, 0x800F2C54, 0x800F2EB8, 0x800F3084 }),
            .visual_limits = .{"Detached poison and Needle burst use shared status art in spell schema 43; native GPU/material and human media review remain open."},
            .remaining_items = .{"Sacrificial Buddha: additional actor/formation qualification, material/GPU review, SFX and media acceptance remain."},
        },
        .appraisal_items = app_out,
        .appraisal_fee = try std.fmt.allocPrint(allocator, "0x{X}; 0x{X}: {d}", .{ view.report.appraisal.check_address, view.report.appraisal.debit_address, view.report.appraisal.fee }),
        .rune_mapping_table = try layout.cite(allocator, "0x{X}; 29 rows after sentinel", &.{rune_mapping_table}),
        .omitted_stock_item_ids = .{},
        .consumers = try addressList(allocator, layout, &.{
            0x801397D0, 0x800D1BE4, 0x800D32B0, 0x800CA38C, 0x800CBBE8,
            0x800D0B74, 0x800D0C08, 0x800D0C60, 0x800D0CD8, 0x800CC164,
            0x800D5548, 0x800D3BC4, 0x800D4014,
        }),
        .port_limits = .{
            "gear/urn/rune-piece sales await their transaction rules",
            "field use requires a living target and refuses no effect; battle use spends at dispatch",
            "balloon acquisition and original item effect graphics remain outside this batch",
            "one bundle per purchase; choose a party member with a free slot",
            "nine inventory slots per member; no starting items",
        },
    });
}

fn addressList(allocator: std.mem.Allocator, layout: Layout, comptime refs: []const u32) ![refs.len][]const u8 {
    var strings: [refs.len][]const u8 = undefined;
    inline for (refs, 0..) |ref, i| strings[i] = try layout.cite(allocator, "0x{X}", &.{ref});
    return strings;
}

test "stable_id matches preparation's regex form" {
    const allocator = std.testing.allocator;
    const cases = [_]struct { in: []const u8, out: []const u8 }{
        .{ .in = "Medicine", .out = "medicine" },
        .{ .in = "Champion's crystal", .out = "champion_s_crystal" },
        .{ .in = "Fine Bone China", .out = "fine_bone_china" },
        .{ .in = "Double-beat crystal", .out = "double_beat_crystal" },
        .{ .in = "Sacrificial Buddha", .out = "sacrificial_buddha" },
    };
    for (cases) |case| {
        const id = try stableId(allocator, case.in);
        defer allocator.free(id);
        try std.testing.expectEqualStrings(case.out, id);
    }
}

test "effect_sine mirrors the lookup's sign and folding" {
    const allocator = std.testing.allocator;
    var body: std.ArrayList(u8) = .empty;
    defer body.deinit(allocator);
    try body.appendNTimes(allocator, 0, sine_table - main_base + 2048 * 2 + 4);
    const base = sine_table - main_base;
    std.mem.writeInt(i16, body.items[base .. base + 2][0..2], 4096, .little);
    std.mem.writeInt(i16, body.items[base + 2048 .. base + 2050][0..2], -100, .little);
    try std.testing.expectEqual(@as(i32, 4096), try effectSine(body.items, .north_america_1_1, 0));
    try std.testing.expectEqual(@as(i32, -100), try effectSine(body.items, .north_america_1_1, 1024));
    // 2048 folds to index 0 with a positive sign; 3072 folds to index
    // 1024 with a negative sign.
    try std.testing.expectEqual(@as(i32, 4096), try effectSine(body.items, .north_america_1_1, 2048));
    try std.testing.expectEqual(@as(i32, 100), try effectSine(body.items, .north_america_1_1, 3072));
}

test "NA 1.0 shop revival reflects inside its 1024-sample sine table" {
    const layout: Layout = .north_america_1_0;
    const offset = layout.address(sine_table) - main_base;
    const body = try std.testing.allocator.alloc(u8, offset + 1024 * 2);
    defer std.testing.allocator.free(body);
    for (0..1024) |i| std.mem.writeInt(i16, body[offset + 2 * i ..][0..2], @intCast(i), .little);
    try std.testing.expectEqual(@as(i32, 1023), try effectSine(body, layout, 1024));
    try std.testing.expectEqual(@as(i32, 895), try effectSine(body, layout, 1152));
    try std.testing.expectEqual(@as(i32, -128), try effectSine(body, layout, 2176));
    try std.testing.expectEqual(@as(i32, -1023), try effectSine(body, layout, 3072));
}

test "shop appraisal requires both the affordability check and the balance store" {
    const body = try std.testing.allocator.alloc(u8, 0x800E10B8 - main_base);
    defer std.testing.allocator.free(body);
    @memset(body, 0);
    const cases = [_]struct { release: ps1.Id, check: u32, load: u32, debit: u32, words: [3]u32 }{
        .{ .release = .europe, .check = 0x800DBC5C, .load = 0x800DBCB8, .debit = 0x800DBCC0, .words = .{ 0x8C62004C, 0x2442FE0C, 0xAC62004C } },
        .{ .release = .japan_1_1, .check = 0x800E104C, .load = 0x800E10A0, .debit = 0x800E10B0, .words = .{ 0x8C430090, 0x2463FE0C, 0xAC430090 } },
    };
    for (cases) |case| {
        const check = body[case.check - main_base ..][0..4];
        const store = body[case.debit + 4 - main_base ..][0..4];
        std.mem.writeInt(u32, check, 0x284201F4, .little);
        std.mem.writeInt(u32, body[case.load - main_base ..][0..4], case.words[0], .little);
        std.mem.writeInt(u32, body[case.debit - main_base ..][0..4], case.words[1], .little);
        std.mem.writeInt(u32, store, case.words[2], .little);
        try std.testing.expectEqual(@as(u32, 500), (try readAppraisalFee(body, case.release)).fee);
        store[0] ^= 4;
        try std.testing.expectError(error.AppraisalFeeChanged, readAppraisalFee(body, case.release));
        store[0] ^= 4;
        check[0] ^= 1;
        try std.testing.expectError(error.AppraisalFeeChanged, readAppraisalFee(body, case.release));
    }
}

test "script_at terminates on end, dispatch and unsupported ops" {
    const allocator = std.testing.allocator;
    // op 30 (length 2) with arg 7, then op 0.
    var data: std.ArrayList(u8) = .empty;
    defer data.deinit(allocator);
    try data.appendSlice(allocator, &.{ 30, 0, 7, 0, 0, 0 });
    const script = try scriptAt(allocator, data.items, 0);
    defer {
        for (script) |command| allocator.free(command.args);
        allocator.free(script);
    }
    try std.testing.expectEqual(@as(usize, 2), script.len);
    try std.testing.expectEqual(@as(u16, 30), script[0].op);
    try std.testing.expectEqual(@as(i16, 7), script[0].args[0]);
    // Unsupported opcode 45 raises.
    try std.testing.expectError(error.UnsupportedScriptOp, scriptAt(allocator, &[_]u8{ 45, 0 }, 0));
}
