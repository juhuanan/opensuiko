//! Decode the numbered encounter banks stored in S2 field overlays. These
//! describe *possible* formations, not victories or complete battle rules.
//! SLUS_009.58 80093A74 indexes area header +0x1c by the original selector.
//! 800BAA2C..800BAA70 chooses a one-based entry in descriptor[1]; repeated
//! entries retain their original random weight. 800BAAD4..800BAB1C walks
//! six signed slots and indexes descriptor[2] for each positive enemy ID.
const std = @import("std");
const wire = @import("s2_ordinary_formations");

pub const Bank = struct {
    data: []const u8,
    base: u32,
    table: usize,
    count: u8,

    fn span(self: Bank, off: usize, size: usize) ![]const u8 {
        if (off > self.data.len or size > self.data.len - off) return error.InvalidBattlePointer;
        return self.data[off..][0..size];
    }
    fn word(self: Bank, off: usize) !u32 {
        return std.mem.readInt(u32, (try self.span(off, 4))[0..4], .little);
    }
    fn ptr(self: Bank, off: usize) !usize {
        const addr = try self.word(off);
        if (addr < self.base or addr - self.base >= self.data.len or addr & 3 != 0) return error.InvalidBattlePointer;
        return addr - self.base;
    }
    fn counted(self: Bank, table: usize) !u8 {
        const count = std.math.cast(u8, try self.word(table)) orelse return error.UnsupportedBattleTable;
        _ = try self.span(table + 4, @as(usize, count) * 4);
        return count;
    }

    /// Null means there is no bank; an unfamiliar non-null layout must not
    /// silently turn into a battle. Caller supplies the detected area load base.
    pub fn open(data: []const u8, base: u32) !?Bank {
        var b: Bank = .{ .data = data, .base = base, .table = 0, .count = 0 };
        const header = try b.ptr(0);
        if (try b.word(header + 28) == 0) return null;
        b.table = try b.ptr(header + 28);
        b.count = try b.counted(b.table);
        return b;
    }
    pub fn encounter(self: Bank, selector: u8) !Encounter {
        if (selector == 0 or selector > self.count or selector == 0xf0) return error.NotAreaBattleSelector;
        const desc = try self.ptr(self.table + @as(usize, selector) * 4);
        const variants = try self.ptr(desc + 4);
        const enemies = try self.ptr(desc + 8);
        return .{
            .bank = self,
            .record_offset = desc,
            .variants = variants,
            .enemies = enemies,
            .variant_count = try self.counted(variants),
            .enemy_count = try self.counted(enemies),
        };
    }
};

/// BP0_FST 8003AA1C..8003AAA0 walks exactly four slots of 24 bytes.
/// A nonzero type enables the slot; byte 1 contributes its selection weight,
/// byte 2 its use limit (zero denotes unlimited). Original hooks are evidence
/// only: a caller may not replace an unknown custom decision with a basic hit.
pub const Move = struct {
    operation: u8,
    weight: u8,
    use_limit: u8,
    /// BP0_FST 80039950 and 80039594 read attack power and accuracy
    /// from the selected move itself, not from the actor's base stats.
    power: u16,
    accuracy: u16,
    /// FST 8003B4CC..8003B524: a nonzero status has a separate post-hit roll.
    status_effect: u8,
    status_chance: u8,
    effect_flags: u16,
    target_flags: u16,
    selection_hook: ?u32,
    action_script: ?u32,

    fn parse(bytes: []const u8) ?Move {
        if (bytes[0] == 0) return null;
        return .{
            .operation = bytes[0],
            .weight = bytes[1],
            .use_limit = bytes[2],
            .power = std.mem.readInt(u16, bytes[4..6], .little),
            .accuracy = std.mem.readInt(u16, bytes[6..8], .little),
            .status_effect = bytes[8],
            .status_chance = bytes[9],
            .effect_flags = std.mem.readInt(u16, bytes[10..12], .little),
            .target_flags = std.mem.readInt(u16, bytes[12..14], .little),
            .selection_hook = optionalAddress(bytes[16..20]),
            .action_script = optionalAddress(bytes[20..24]),
        };
    }
};
fn optionalAddress(b: *const [4]u8) ?u32 {
    const address = std.mem.readInt(u32, b, .little);
    return if (address == 0) null else address;
}

/// BP0_AFT 8002DD9C..8002DDF4 adds currency for each defeated enemy;
/// 8002E0C8..8002E218 walks its three cumulative drop weights in order.
/// Special drops, inventory validation and boosts are separate result steps.
pub const Drop = wire.Drop;
pub const Defeat = struct {
    base_potch: u16,
    potch_multiplier: u8,
    drops: [3]Drop,

    fn parse(bytes: []const u8) Defeat {
        var out: Defeat = .{
            .base_potch = std.mem.readInt(u16, bytes[0x94..0x96], .little),
            .potch_multiplier = if (std.mem.readInt(u16, bytes[0xa2..0xa4], .little) & 2 != 0) 10 else 1,
            .drops = undefined,
        };
        for (&out.drops, 0..) |*drop, i| drop.* = .{
            .item = bytes[0x96 + 2 * i],
            .item_type = bytes[0x97 + 2 * i],
            .weight = bytes[0x9c + i],
        };
        return out;
    }
};

/// BP0_FST 80043450..800434CC rolls 0..99 and chooses selector if the
/// roll is less than its rate, otherwise selector 0. Other status/gear
/// branches run before this strategy selection.
pub const Targeting = wire.Targeting;

pub const Member = struct {
    local_id: u8,
    record_offset: usize,
    encoded_name: []const u8,
    /// Animation/action script table attached to the battle actor at 800C7F68.
    /// Do not confuse it with the custom decision function at +0xb4.
    behavior_offset: usize,
    ai_override: ?u32,
    targeting: Targeting,
    moves: [4]?Move,
    defeat: Defeat,
    /// Enemy intake at BP0_FST 80041574..800415F8: row zero of the
    /// elemental table and flags are independent (bit 0x100 nulls damage).
    neutral_resistance: u8,
    standard_attack_resistance: u8, // FST 8003CB88: independent from elemental intake
    combat_flags: u16,
    /// 800C7E40 passes this relocated graphics section to the actor constructor.
    sprite_offset: usize,
    level: u8,
    max_hp: u16,
    /// SLUS 800C7D3C copies these words verbatim to the combatant.
    stats: [7]u16,
    /// Original engine axes, after the spawn-time offsets at 800C7ED4.
    position: [3]i32,
};
pub const Setup = wire.Formation;
pub const Formation = struct {
    setup: Setup,
    record_offset: usize,
    /// Original formation +16. The S2 cleanup dispatcher queries bit 29
    /// on party defeat; this is not the encounter descriptor or enemy flags.
    native_flags: u32,
    slots: [6]?Member,
};
pub const Encounter = struct {
    bank: Bank,
    record_offset: usize,
    variants: usize,
    enemies: usize,
    variant_count: u8,
    enemy_count: u8,

    pub fn formation(self: Encounter, index: u8) !Formation {
        if (index == 0 or index > self.variant_count) return error.InvalidFormationIndex;
        const off = try self.bank.ptr(self.variants + @as(usize, index) * 4);
        const slots = try self.bank.span(off + 10, 6);
        const layout = try self.bank.ptr(off + 24);
        const pos = try self.bank.ptr(layout);
        const head = try self.bank.span(off, 10);
        var setup: Setup = .{ .declared_enemies = head[0], .preloads = @splat(null), .turn_override = self.bank.word(layout + 20) catch null };
        if (self.bank.span(layout + 8, 8)) |hooks| {
            setup.playback_hooks = .{ .entry = std.mem.readInt(u32, hooks[0..4], .little), .ending = std.mem.readInt(u32, hooks[4..8], .little), .terminal = self.bank.word(layout + 16) catch null };
        } else |_| {} // an older/short layout cannot grant playback
        for (head[4..10], 0..) |id, i| {
            if (id == 0) continue;
            if (id > self.enemy_count or id >= 128) return error.InvalidS2Preload;
            const record = try self.bank.ptr(self.enemies + @as(usize, id) * 4);
            _ = try self.bank.span(record, 0xc0);
            const graphics = try self.bank.ptr(record + 0xbc);
            const header = self.bank.span(graphics, 32) catch null;
            const sheet: ?wire.backdrop.layout.Sheet = if (header) |s| switch (s[5] & 0xe0) {
                0x20, 0x40, 0x80 => if (s[4] != 0 and s[4] <= wire.backdrop.layout.max_sheet_pages and s[5] & 31 != 0)
                    .{ .count = s[4], .flags = s[5] }
                else
                    null,
                else => null,
            } else null;
            setup.preloads[i] = .{ .local_id = id, .enemy_offset = record, .graphics_offset = graphics, .sheet = sheet };
        }
        var formation_data: Formation = .{ .setup = setup, .record_offset = off, .native_flags = try self.bank.word(off + 16), .slots = @splat(null) };
        for (slots, 0..) |id, i| {
            if (id == 0) continue;
            if (@as(i8, @bitCast(id)) < 0) return error.UnsupportedEnemySlot;
            if (id > self.enemy_count) return error.InvalidFormationEnemy;
            const record = try self.bank.ptr(self.enemies + @as(usize, id) * 4);
            const bytes = try self.bank.span(record, 0xc0);
            var moves: [4]?Move = undefined;
            for (&moves, 0..) |*move, k| move.* = Move.parse(bytes[0x24 + 24 * k ..][0..24]);
            var stats: [7]u16 = undefined;
            for (&stats, 0..) |*stat, k| stat.* = std.mem.readInt(u16, bytes[16 + 2 * k ..][0..2], .little);
            const coords = try self.bank.span(pos + 6 * i, 6);
            var position: [3]i32 = undefined;
            for (&position, 0..) |*coord, k| coord.* = std.mem.readInt(i16, coords[2 * k ..][0..2], .little);
            position[0] -= 170;
            position[2] += bytes[0xa4];
            formation_data.slots[i] = .{
                .local_id = id,
                .ai_override = optionalAddress(bytes[0xb4..0xb8]),
                .targeting = .{ .selector = bytes[0xb0], .rate = bytes[0xb1] },
                .moves = moves,
                .defeat = Defeat.parse(bytes),
                .neutral_resistance = bytes[0x84],
                .standard_attack_resistance = bytes[0x8e],
                .combat_flags = std.mem.readInt(u16, bytes[0xa2..0xa4], .little),
                .behavior_offset = try self.bank.ptr(record + 0xb8),
                .sprite_offset = try self.bank.ptr(record + 0xbc),
                .record_offset = record,
                .encoded_name = std.mem.sliceTo(bytes[0..16], 0),
                .level = bytes[32],
                .max_hp = std.mem.readInt(u16, bytes[30..32], .little),
                .stats = stats,
                .position = position,
            };
        }
        try setup.validate(slots[0..6].*);
        return formation_data;
    }
};

const fixture_base: u32 = 0x1000;
fn put(d: []u8, off: usize, v: u32) void {
    std.mem.writeInt(u32, d[off..][0..4], v, .little);
}
/// Shared synthetic fixture for native parser and package round-trip tests;
/// no original game bytes are part of the source tree.
pub fn sample() [352]u8 {
    if (!@import("builtin").is_test) @compileError("synthetic battle fixture is test only");
    var d: [352]u8 = @splat(0);
    put(&d, 0, fixture_base + 4);
    put(&d, 32, fixture_base + 36);
    put(&d, 36, 1);
    put(&d, 40, fixture_base + 44);
    put(&d, 48, fixture_base + 56);
    put(&d, 52, fixture_base + 68);
    put(&d, 56, 2);
    put(&d, 60, fixture_base + 76);
    put(&d, 64, fixture_base + 76); // repeated selection is significant
    put(&d, 68, 1);
    put(&d, 72, fixture_base + 112);
    d[76] = 2;
    d[80] = 1;
    put(&d, 76 + 16, 0xa0000001); // native formation flags, not its enemy or encounter table
    put(&d, 100, fixture_base + 280);
    put(&d, 280, fixture_base + 284);
    put(&d, 112 + 0xb8, fixture_base + 328);
    put(&d, 112 + 0xbc, fixture_base + 320);
    put(&d, 140, (23 << 16) | 7);
    put(&d, 128, (9 << 16) | 11);
    d[112 + 0xa4] = 2;
    d[290] = 30;
    d[86..92].* = .{ 0, 1, 0, 1, 0, 0 };
    d[112] = 0x3b;
    d[144] = 9;
    return d;
}
test "area selector preserves weighted formations, empty positions and enemy provenance" {
    const d = sample();
    const b = (try Bank.open(&d, fixture_base)).?;
    const e = try b.encounter(1);
    try std.testing.expectEqual(@as(u8, 2), e.variant_count);
    const f = try e.formation(2);
    try std.testing.expectEqual((try e.formation(1)).record_offset, f.record_offset);
    try std.testing.expectEqual(@as(u32, 0xa0000001), f.native_flags);
    try std.testing.expect(f.slots[0] == null and f.slots[2] == null and f.slots[4] == null);
    try std.testing.expectEqual(@as(u8, 9), f.slots[3].?.level);
    try std.testing.expectEqual(@as(u16, 23), f.slots[3].?.max_hp);
    try std.testing.expectEqual(@as(u16, 11), f.slots[3].?.stats[0]);
    try std.testing.expectEqual([3]i32{ -140, 0, 2 }, f.slots[1].?.position);
    try std.testing.expectEqualSlices(u8, &.{0x3b}, f.slots[1].?.encoded_name);
    try std.testing.expectError(error.NotAreaBattleSelector, b.encounter(0));
    try std.testing.expectError(error.InvalidFormationIndex, e.formation(3));
}
test "distinguish absent, unsupported and corrupted battle banks" {
    var d = sample();
    put(&d, 32, 0);
    try std.testing.expect(try Bank.open(&d, fixture_base) == null);
    put(&d, 32, fixture_base + 36);
    put(&d, 36, fixture_base + 44);
    try std.testing.expectError(error.UnsupportedBattleTable, Bank.open(&d, fixture_base));
    put(&d, 36, 1);
    const e = try (try Bank.open(&d, fixture_base)).?.encounter(1);
    d[88] = 2;
    try std.testing.expectError(error.InvalidFormationEnemy, e.formation(1));
    d[88] = 0;
    d[88] = 0xff;
    try std.testing.expectError(error.UnsupportedEnemySlot, e.formation(1));
    d[88] = 0;
    put(&d, 72, fixture_base + 324);
    try std.testing.expectError(error.InvalidBattlePointer, e.formation(1));
}

test "constructor uses declared count and a distinct checked preload resource list" {
    var d = sample();
    const e = try (try Bank.open(&d, fixture_base)).?.encounter(1);
    const row = try e.formation(1);
    try std.testing.expectEqual(@as(u8, 2), row.setup.declared_enemies);
    try std.testing.expectEqual(@as(usize, 112), row.setup.preloads[0].?.enemy_offset);
    try std.testing.expectEqual(@as(usize, 320), row.setup.preloads[0].?.graphics_offset);
    try std.testing.expectEqual(@as(u8, 1), row.setup.preloads[0].?.local_id);
    try std.testing.expect(row.setup.preloads[1] == null and row.slots[0] == null and row.slots[1] != null and row.slots[3] != null);
    d[76] = 1;
    try std.testing.expectError(error.InvalidS2SetupCount, e.formation(1));
    d[76] = 2;
    d[80] = 0;
    try std.testing.expectError(error.MissingS2Preload, e.formation(1));
    d[81] = 1;
    try std.testing.expectError(error.InvalidS2Preload, e.formation(1));
    d[80] = 1;
    try std.testing.expectError(error.InvalidS2Preload, e.formation(1));
}

test "action slots and defeat data keep source holes, limits, hooks and item type" {
    var d = sample();
    const record = 112;
    const slot = record + 0x24 + 24 * 2;
    d[slot .. slot + 3].* = .{ 1, 75, 3 };
    std.mem.writeInt(u16, d[slot + 4 ..][0..2], 321, .little);
    std.mem.writeInt(u16, d[slot + 10 ..][0..2], 0x10, .little);
    std.mem.writeInt(u16, d[slot + 6 ..][0..2], 48, .little);
    d[slot + 8 ..][0..2].* = .{ 4, 75 };
    d[record + 0xb0 ..][0..2].* = .{ 3, 25 };
    put(&d, slot + 16, 0x80012344);
    put(&d, record + 0xb4, 0x80043210);
    std.mem.writeInt(u16, d[record + 0x94 ..][0..2], 260, .little);
    d[record + 0x84] = 3;
    d[record + 0x8e] = 2;
    std.mem.writeInt(u16, d[record + 0xa2 ..][0..2], 0x102, .little);
    d[record + 0x98 ..][0..2].* = .{ 41, 0x10 };
    d[record + 0x9d] = 7;
    const encounter = try (try Bank.open(&d, fixture_base)).?.encounter(1);
    const enemy = (try encounter.formation(1)).slots[1].?;
    try std.testing.expect(enemy.moves[0] == null and enemy.moves[1] == null and enemy.moves[3] == null);
    try std.testing.expectEqual(@as(?u32, 0x80043210), enemy.ai_override);
    const move = enemy.moves[2].?;
    try std.testing.expectEqual(@as(u8, 75), move.weight);
    try std.testing.expectEqual(@as(u8, 3), move.use_limit);
    try std.testing.expectEqual(@as(u16, 321), move.power);
    try std.testing.expectEqual(@as(u16, 48), move.accuracy);
    try std.testing.expectEqual(@as(u8, 4), move.status_effect);
    try std.testing.expectEqual(@as(u8, 75), move.status_chance);
    try std.testing.expectEqual(Targeting{ .selector = 3, .rate = 25 }, enemy.targeting);
    try std.testing.expectEqual(@as(u16, 0x10), move.effect_flags);
    try std.testing.expectEqual(@as(?u32, 0x80012344), move.selection_hook);
    try std.testing.expect(move.action_script == null);
    try std.testing.expectEqual(@as(u8, 2), enemy.standard_attack_resistance);
    try std.testing.expectEqual(@as(u16, 0x102), enemy.combat_flags);
    try std.testing.expectEqual(@as(u8, 3), enemy.neutral_resistance);
    try std.testing.expectEqual(@as(u16, 260), enemy.defeat.base_potch);
    try std.testing.expectEqual(@as(u8, 10), enemy.defeat.potch_multiplier);
    try std.testing.expectEqual(Drop{ .item = 41, .item_type = 0x10, .weight = 7 }, enemy.defeat.drops[1]);
}
