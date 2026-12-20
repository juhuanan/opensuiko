//! War scenario rules, v4 packet parity. Setup evaluation is static and
//! covers the retained all-recruits/zero-draw initial state, not a MIPS VM.
const std = @import("std");
const source = @import("war_source.zig");
const text = @import("war_text.zig");
const identity = @import("identity.zig");
const zon = @import("zon_fmt.zig");
const read = source.read;
const Allocator = std.mem.Allocator;
const Overlay = source.Overlay;

const leader_count = 108;
const team_count = 36;
const combatant_stride = 6;
const garan_selector = 1;

const UnitState = enum(u8) {
    idle,
    reset,
    move,
    melee,
    ranged,
    effect,
    impact,
    retiring,
    retreat,
    special_wait,
    special_move,
    inert,
    finished,
};

const Loss = struct { routine: u32, troops_per_record: u16 };

fn recordLoss(raw: []const u8, release: @import("ps1_release.zig").Id) !Loss {
    var result: ?Loss = null;
    if (release == .japan_original) {
        var cursor: usize = 0x7E00;
        while (cursor < 0x8400) : (cursor += 4) {
            if (try read(u32, raw, cursor) != 0x3084FFFF or try read(u32, raw, cursor + 4) != 0x14800008) continue;
            const hi_w = try read(u32, raw, cursor + 8);
            const lo_w = try read(u32, raw, cursor + 0x28);
            const srl_w = try read(u32, raw, cursor + 0x3C);
            if (hi_w >> 16 != 0x3C02 or lo_w >> 16 != 0x3442 or
                try read(u32, raw, cursor + 0x2C) != 0x00820019 or
                try read(u32, raw, cursor + 0x38) != 0x00001010 or
                (srl_w & 0xFFFFF83F) != 0x00021002 or
                try read(u32, raw, cursor + 0x54) != 0x14A00008 or
                try read(u32, raw, cursor + 0x58) != hi_w) continue;
            const magic: u64 = ((@as(u64, hi_w & 0xFFFF)) << 16) | (lo_w & 0xFFFF);
            const sh: u6 = @intCast((srl_w >> 6) & 31);
            const num: u64 = (@as(u64, 1) << (@as(u6, 32) + sh)) + magic - 1;
            const cost: u16 = @intCast(num / magic);
            if (result != null or cost == 0) return error.UnresolvedWarRecordDivisor;
            result = .{ .routine = source.base + @as(u32, @intCast(cursor)), .troops_per_record = cost };
        }
        return result orelse error.UnresolvedWarRecordDivisor;
    }
    var cursor: usize = 0x8000;
    while (cursor < 0x8500) : (cursor += 4) {
        if (try read(u32, raw, cursor) != 0x3083FFFF or try read(u32, raw, cursor + 4) != 0x14600008) continue;
        const divisor = try read(u32, raw, cursor + 8);
        if (divisor >> 16 != 0x3402 or try read(u32, raw, cursor + 0x58) != 0x14600008 or
            try read(u32, raw, cursor + 0x5C) != divisor or try read(u32, raw, cursor + 0x28) != 0x0062001B or
            try read(u32, raw, cursor + 0x7C) != 0x0062001B) continue;
        const cost: u16 = @truncate(divisor);
        if (result != null or cost == 0) return error.UnresolvedWarRecordDivisor;
        result = .{ .routine = source.base + @as(u32, @intCast(cursor)), .troops_per_record = cost };
    }
    return result orelse error.UnresolvedWarRecordDivisor;
}

const Leader = struct {
    id: usize,
    record_offset: usize,
    troops: u16,
    flags: u8,
    unit_class: u8,
    attack_class: u8,
    variant: u8,
    member_ids: []const u16,
};

fn combatantTable(raw: []const u8, release: @import("ps1_release.zig").Id) !usize {
    const first_troop_field = try source.address(raw, switch (release) {
        .japan_1_1 => 0x5B0,
        .japan_original => 0x5B4,
        else => 0x5C0,
    });
    return source.offset(raw, first_troop_field - 4);
}

fn leaders(allocator: Allocator, raw: []const u8, release: @import("ps1_release.zig").Id) ![]const Leader {
    const table = try combatantTable(raw, release);
    const members = try source.bytes(raw, table + leader_count * combatant_stride, team_count * 3);
    const rows = try allocator.alloc(Leader, leader_count);
    for (rows, 0..) |*row, id| {
        const offset = table + id * combatant_stride;
        const fields = try source.bytes(raw, offset, 4);
        const team: []const u16 = if (id >= team_count) &.{} else team: {
            const ids = try allocator.alloc(u16, 3);
            for (ids, 0..) |*member, i| member.* = members[id * 3 + i];
            break :team ids;
        };
        row.* = .{
            .id = id,
            .record_offset = offset,
            .troops = try read(u16, raw, offset + 4),
            .flags = fields[0],
            .unit_class = fields[1],
            .attack_class = fields[2],
            .variant = fields[3],
            .member_ids = team,
        };
    }
    return rows;
}

const Unit = struct {
    x: i32,
    y: i32,
    target_x: i32,
    target_y: i32,
    velocity_x: i32,
    velocity_y: i32,
    state: UnitState,
    state_code: u8,
    secondary_state: u8,
    counter: i16,
};
const Side = struct {
    total_records: u32 = 0,
    remaining_records: u32 = 0,
    records: []const Unit = &.{},
};
const Initial = struct {
    initial_army_troops: u16,
    scenario_parameter: u16,
    initial_stage: u8 = 5,
    sides: [2]Side,
    proof: struct {
        initializer: []const u8 = "MAIN/overlay 0x8001053C then scenario setup 0x80010990 under bounded instruction execution",
        total_address: u32,
        parameter_address: u32,
        unit_table_address: u32,
        unit_count_address: u32,
        record_stride: u8 = 28,
        coordinate_rule: []const u8 = "signed((word << 16) >> 20)",
        setup_instruction_calls: u32,
    },
};

const movement_witness = .{
    .{ 0x8CC4, 0x244200B4 }, .{ 0x8D3C, 0x2403FF4C }, .{ 0x8DC0, 0x24420046 },
    .{ 0x771C, 0x0C005D28 }, .{ 0x7614, 0x24420032 }, .{ 0x7658, 0x0C006026 },
    .{ 0x765C, 0x2446000C }, .{ 0x7674, 0x34030002 }, .{ 0x767C, 0xA0430018 },
};
const japan_movement_witness = .{
    .{ 0x8B2C, 0x244200B4 }, .{ 0x8BA4, 0x2403FF4C }, .{ 0x8C28, 0x24420046 },
    .{ 0x7584, 0x0C005CC2 }, .{ 0x747C, 0x24420032 }, .{ 0x74C0, 0x0C005FC0 },
    .{ 0x74C4, 0x2446000C }, .{ 0x74DC, 0x34030002 }, .{ 0x74E4, 0xA0430018 },
};
const japan_original_movement_witness = .{
    .{ 0x8860, 0x246300B4 }, .{ 0x88C4, 0x2402FF4C }, .{ 0x8934, 0x24630046 },
    .{ 0x7308, 0x0C005C2A }, .{ 0x720C, 0x24630032 }, .{ 0x7240, 0x0C005F1D },
    .{ 0x723C, 0x24C6000C }, .{ 0x725C, 0x34030002 }, .{ 0x7264, 0xA0430018 },
};

fn witnessCoordinate(word: i32) i32 {
    // Only the low halfword survives the original signed shift sequence.
    const low: i16 = @truncate(word);
    return @as(i32, low) * 4096;
}

fn startingSide(allocator: Allocator, raw: []const u8, side: usize, troops: u16, divisor: u16, target_table: usize, release: @import("ps1_release.zig").Id, jp0_extra: usize) !Side {
    const count = 1 + @as(u32, troops / divisor);
    const x_off: usize = switch (release) {
        .japan_original => (if (side == 0) @as(usize, 0x8860) else 0x88C4) + jp0_extra,
        .japan_1_1 => (if (side == 0) @as(usize, 0x8CC4) else 0x8D3C) - 0x198,
        else => if (side == 0) 0x8CC4 else 0x8D3C,
    };
    const y_off: usize = switch (release) {
        .japan_original => 0x8934 + jp0_extra,
        .japan_1_1 => 0x8DC0 - 0x198,
        else => 0x8DC0,
    };
    const dy_off: usize = switch (release) {
        .japan_original => 0x720C,
        .japan_1_1 => 0x7614 - 0x198,
        else => 0x7614,
    };
    const spd_off: usize = switch (release) {
        .japan_original => 0x723C,
        .japan_1_1 => 0x765C - 0x198,
        else => 0x765C,
    };
    const x = @as(i32, source.signedImmediate(try read(u32, raw, x_off))) * 16;
    const y = @as(i32, source.signedImmediate(try read(u32, raw, y_off))) * 16;
    const destination_x: i32 = try read(i16, raw, target_table + side * 4);
    const destination_y = source.signedImmediate(try read(u32, raw, dy_off));
    const speed = source.signedImmediate(try read(u32, raw, spd_off));
    if (speed <= 0) return error.UnrecognizedWarMovement;
    const dx = destination_x * 16 - x;
    const dy = @as(i32, destination_y) * 16 - y;
    const counter = @abs(dx) / @as(u32, @intCast(speed));
    if (counter == 0 or counter > std.math.maxInt(i16) or @abs(dy) >= @abs(dx)) return error.UnrecognizedWarMovement;
    const step_x = if (dx > 0) speed else -speed;
    const step_y = @divTrunc(dy, @as(i32, @intCast(counter)));
    // v4 names fields by their raw word positions rather than by the
    // initializer's movement meaning; keep that projection at this boundary.
    const unit: Unit = .{
        .x = witnessCoordinate(x),
        .y = witnessCoordinate(y),
        .target_x = witnessCoordinate(step_x),
        .target_y = witnessCoordinate(step_y),
        .velocity_x = witnessCoordinate(destination_x),
        .velocity_y = 0,
        .state = .move,
        .state_code = @backingInt(UnitState.move),
        .secondary_state = 0,
        .counter = @intCast(counter),
    };
    const records = try allocator.alloc(Unit, count);
    @memset(records, unit);
    return .{ .total_records = count, .remaining_records = count, .records = records };
}

fn initialized(allocator: Allocator, overlay: Overlay, roster: []const Leader, divisor: u16) !Initial {
    const raw = overlay.raw;
    const release = overlay.release;
    const jp = release == .japan_1_1;
    const jp0 = release == .japan_original;
    const late_shift: usize = if (jp) 0x198 else 0;
    const parameter_load = try read(u32, raw, if (jp0) 0x618 else if (jp) 0x5D8 else 0x5E8);
    if (parameter_load >> 16 != 0x3402) return error.UnrecognizedWarInitializer;
    const parameter: u16 = @truncate(parameter_load);
    var total: u16 = 0;
    var sides: [2]Side = @splat(.{});
    const jp0_call = if (jp0) try source.callTarget(raw, 0x5A0) else 0;
    const jp0_extra: usize = if (jp0_call == 0x8001A984) 4 else 0;
    const ordinary = if (jp0) switch (jp0_call) {
        0x8001A980, 0x8001A984 => true,
        0x8001A994, 0x8001A998, 0x8001AA5C => false,
        else => return error.UnrecognizedWarRecruitQuery,
    } else if (jp) switch (try source.callTarget(raw, 0x59C)) {
        0x8001AD64 => true,
        0x8001AD78, 0x8001AE60 => false,
        else => return error.UnrecognizedWarRecruitQuery,
    } else switch (try source.callTarget(raw, 0x5AC)) {
        0x8001AEFC => true,
        0x8001AF10, 0x8001AFF8 => false,
        else => return error.UnrecognizedWarRecruitQuery,
    };
    if (ordinary) {
        for (roster) |leader| total +%= leader.troops;
        if (jp0) {
            if (try read(u32, raw, 0x86C4 + jp0_extra) != 0xA6020000) return error.UnrecognizedWarCountWriter;
            inline for (japan_original_movement_witness) |instruction| {
                const off = if (instruction[0] >= 0x8000) instruction[0] + jp0_extra else instruction[0];
                if (try read(u32, raw, off) != instruction[1]) return error.UnrecognizedWarMovement;
            }
        } else {
            if (try read(u32, raw, 0x8AD0 - late_shift) != 0x34030000 | @as(u32, divisor) or
                try read(u32, raw, 0x8B08 - late_shift) != 0xA6020000) return error.UnrecognizedWarCountWriter;
            if (jp) {
                inline for (japan_movement_witness) |instruction| {
                    if (try read(u32, raw, instruction[0]) != instruction[1]) return error.UnrecognizedWarMovement;
                }
            } else {
                inline for (movement_witness) |instruction| {
                    if (try read(u32, raw, instruction[0]) != instruction[1]) return error.UnrecognizedWarMovement;
                }
            }
        }
        const destinations = try source.offset(raw, try source.address(raw, if (jp0) 0x72E8 else 0x76F8 - late_shift));
        sides = .{
            try startingSide(allocator, raw, 0, total, divisor, destinations, release, jp0_extra),
            try startingSide(allocator, raw, 1, parameter, divisor, destinations, release, jp0_extra),
        };
    }
    const unit_table_off: usize = if (jp0) 0x8134 else 0x857C - late_shift;
    const unit_count_off: usize = if (jp0) 0x8110 else 0x8554 - late_shift;
    return .{
        .initial_army_troops = total,
        .scenario_parameter = parameter,
        .sides = sides,
        .proof = .{
            .total_address = try source.address(raw, if (jp0) 0x590 else if (jp) 0x58C else 0x59C),
            .parameter_address = try source.address(raw, if (jp0) 0x61C else if (jp) 0x5DC else 0x5EC),
            // Scripted overlays have unrelated instructions here. The v4
            // Python witness still prints the halves; never dereference these.
            .unit_table_address = if (ordinary) try source.address(raw, unit_table_off) else try source.addressFromHalves(raw, unit_table_off),
            .unit_count_address = if (ordinary) try source.address(raw, unit_count_off) else try source.addressFromHalves(raw, unit_count_off),
            .setup_instruction_calls = overlay.contract.setup_calls,
        },
    };
}

const LifecycleKind = enum { scripted, unit_battle };
const Transition = struct {
    phase: u8,
    ticks: u16,
    next: u8,
    terminal: bool = false,
};

const Lifecycle = struct {
    kind: LifecycleKind,
    phase_entry: u32,
    phase_state_address: u32,
    main_state_address: u32,
    phase_table_address: u32,
    phase_table: [17]u32,
    wait_phase: u8 = 9,
    dispatch_phase: u8 = 13,
    confirmation_count: u8,
    second_confirmation_phase: u8 = 14,
    completion_main_phase: u8 = 0,
    transitions: []const Transition = &.{
        .{ .phase = 0, .ticks = 1, .next = 2 },
        .{ .phase = 2, .ticks = 128, .next = 3 },
        .{ .phase = 3, .ticks = 248, .next = 4 },
        .{ .phase = 4, .ticks = 41, .next = 5 },
        .{ .phase = 5, .ticks = 198, .next = 6 },
        .{ .phase = 6, .ticks = 128, .next = 7 },
        .{ .phase = 7, .ticks = 1, .next = 8 },
        .{ .phase = 8, .ticks = 62, .next = 13 },
        .{ .phase = 10, .ticks = 81, .next = 13 },
        .{ .phase = 11, .ticks = 61, .next = 7 },
        .{ .phase = 14, .ticks = 1, .next = 14, .terminal = true },
    },
    proof: []const u8 = "Direct 0x800104A8 call target and 17-entry phase table; zero-force scenes reach two phase-9 confirmations at call 1161, ordinary battles reach four at call 1576 before phase-14 cleanup.",
};

fn lifecycle(raw: []const u8, initial: Initial, release: @import("ps1_release.zig").Id) !Lifecycle {
    const entry = try source.callTarget(raw, if (release.isJapanese()) 0x498 else 0x4A8);
    const offset = try source.offset(raw, entry);
    const table_address = try source.address(raw, offset + if (release == .japan_original) @as(usize, 0x2C) else 0x30);
    const table_offset = try source.offset(raw, table_address);
    var table: [17]u32 = undefined;
    for (&table, 0..) |*phase, i| {
        phase.* = try read(u32, raw, table_offset + 4 * i);
        _ = try source.offset(raw, phase.*);
    }
    const scripted = initial.sides[0].total_records == 0 and initial.sides[1].total_records == 0;
    return .{
        .kind = if (scripted) .scripted else .unit_battle,
        .phase_entry = entry,
        .phase_state_address = try source.address(raw, offset),
        .main_state_address = try source.address(raw, switch (release) {
            .japan_1_1 => 0x378,
            .japan_original => 0x37C,
            else => 0x368,
        }),
        .phase_table_address = table_address,
        .phase_table = table,
        .confirmation_count = if (scripted) 2 else 4,
    };
}

const EnemyPolicy = struct {
    range_address: u32,
    action_map_address: u32,
    ranges: [5][2]u16,
    action_map: [9]u16,
    selector: []const u8 = "0x8001AFDC; candidate=start+rand//(32767//span); retry used candidates; reset after group 4",
};

fn enemyPolicy(raw: []const u8, attacks: []const text.Attack) !EnemyPolicy {
    const ranges_offset = attacks[0].offset + attacks.len * text.attack_stride;
    const action_offset = ranges_offset + 12;
    const ranges = try source.bytes(raw, ranges_offset, 10);
    const actions = try source.bytes(raw, action_offset, 9);
    var policy: EnemyPolicy = .{
        .range_address = source.base + @as(u32, @intCast(ranges_offset)),
        .action_map_address = source.base + @as(u32, @intCast(action_offset)),
        .ranges = undefined,
        .action_map = undefined,
    };
    for (&policy.ranges, 0..) |*range, i| {
        const start = ranges[2 * i];
        const end = ranges[2 * i + 1];
        if (start > end or end >= attacks.len) return error.InvalidWarAttackRange;
        range.* = .{ start, end };
    }
    for (actions, &policy.action_map) |code, *action| {
        if (code > 2) return error.InvalidWarActionMap;
        action.* = code;
    }
    return policy;
}

const Scenario = struct {
    selector: usize,
    id: []const u8,
    source: source.Provenance,
    initial: Initial,
    lifecycle: Lifecycle,
    attacks: []const text.Attack,
    enemy_policy: ?EnemyPolicy,
    leaders: []const Leader,
    content_sha256: []const u8 = "",
};
const Variant = struct {
    selector: usize,
    id: []const u8,
    initial_army_troops: u16,
    scenario_parameter: u16,
    side_record_counts: [2]u32,
    troop_loss_routine: u32,
    troops_per_record: u16,
    attack_offsets: []const usize,
    lifecycle: LifecycleKind,
    scenario_content_sha256: []const u8,
    policy: []const u8,
};

fn identifiedScenario(allocator: Allocator, scenario: Scenario) !Scenario {
    var s = scenario;
    s.content_sha256 = "";
    const bytes = try zon.stringifyAlloc(allocator, s);
    defer allocator.free(bytes);
    s.content_sha256 = try zon.sha256HexAlloc(allocator, bytes);
    return s;
}

const state_names = .{
    .@"0" = "idle",
    .@"1" = "reset",
    .@"2" = "move",
    .@"3" = "melee",
    .@"4" = "ranged",
    .@"5" = "effect",
    .@"6" = "impact",
    .@"7" = "retiring",
    .@"8" = "retreat",
    .@"9" = "special_wait",
    .@"10" = "special_move",
    .@"11" = "inert",
    .@"12" = "finished",
};

const RuleCell = struct { code: u8, category: u8, enemy_survivors: []const u8, player_survivors: []const u8 };
fn ruleCell(code: u8, category: u8, enemy: []const u8, player: []const u8) RuleCell {
    return .{ .code = code, .category = category, .enemy_survivors = enemy, .player_survivors = player };
}
const ordinary_contract = .{
    .action_map = [9]u16{ 2, 0, 1, 1, 2, 0, 0, 1, 2 },
    .strength = "P=teamStrength+player_troops//3000; E=enemyAttackPower+enemy_troops//3000; T=teamStrength; Q=enemyAttackPower; R=rand//541",
    .cells = [9]RuleCell{
        ruleCell(0, 0, "130P+R-30", "80P+R-30"),
        ruleCell(0, 1, "120P+R-30", "0"),
        ruleCell(0, 2, "200T", "0"),
        ruleCell(1, 0, "0", "200Q"),
        ruleCell(1, 1, "80P+R-30", "130P+R-30"),
        ruleCell(1, 2, "0", "120E+R-30"),
        ruleCell(2, 0, "100P+R-30", "100E+R-30"),
        ruleCell(2, 1, "90P+R-30", "90E+R-30"),
        ruleCell(2, 2, "200T", "0"),
    },
    .source = "0x80014F24 team category; 0x8001AA30 strength; 0x8001B610 action matrix and ratio inputs",
};
const special_contract = .{
    .teams = .{ .@"24" = "thieves", .@"32" = "strategists", .@"33" = "ninja", .@"34" = "dragon_knights", .@"35" = "merchants" },
    .ninja = .{ .effect = "reveal selected enemy attack", .source = "0x8002051C" },
    .thieves = .{ .roll = "rand//8191 >= 3", .reward = "min(2000,999999-current_bits)", .source = "0x80020954;0x80020E1C" },
    .strategists = .{ .effect = "store teamStrength as charge boost", .source = "0x80021220;0x8001AA30" },
    .dragon_knights = .{ .roll = "rand//8191 != 0", .damage = "quarter if player_reference < enemy_troops//8 else eighth; player loss=player_troops+damage; enemy loss=damage", .source = "0x800213D0;0x800215A4;0x800218B4" },
    .merchants = .{ .effect = "enemy_troops//4 loss unless enemy attack type==1", .source = "0x80021AF4;0x80021B44" },
};

pub fn compile(io: std.Io, allocator: Allocator, image: anytype) ![]const u8 {
    return compileOverlays(allocator, try source.load(io, allocator, image));
}

pub fn compileOverlays(allocator: Allocator, overlays: [source.selector_count]Overlay) ![]const u8 {
    var garan_roster: []const Leader = undefined;
    var scenarios: [source.selector_count]Scenario = undefined;
    var variants: [source.selector_count]Variant = undefined;
    var costs: [source.selector_count]u16 = undefined;
    for (overlays, &scenarios, &variants, &costs) |overlay, *sc_out, *variant, *cost| {
        const raw = overlay.raw;
        const roster = try leaders(allocator, raw, overlay.release);
        if (overlay.selector == garan_selector) garan_roster = roster;
        const loss = try recordLoss(raw, overlay.release);
        cost.* = loss.troops_per_record;
        const initial = try initialized(allocator, overlay, roster, cost.*);
        const flow = try lifecycle(raw, initial, overlay.release);
        const attacks = try text.attackRows(allocator, overlay);
        sc_out.* = try identifiedScenario(allocator, Scenario{
            .selector = overlay.selector,
            .id = overlay.contract.id,
            .source = overlay.source,
            .initial = initial,
            .lifecycle = flow,
            .attacks = attacks,
            .enemy_policy = if (flow.kind == .unit_battle) try enemyPolicy(raw, attacks) else null,
            .leaders = roster,
        });
        const attack_offsets = try allocator.alloc(usize, attacks.len);
        for (attacks, attack_offsets) |attack, *off| off.* = attack.offset;
        variant.* = .{
            .selector = overlay.selector,
            .id = overlay.contract.id,
            .initial_army_troops = initial.initial_army_troops,
            .scenario_parameter = initial.scenario_parameter,
            .side_record_counts = .{ initial.sides[0].total_records, initial.sides[1].total_records },
            .troop_loss_routine = loss.routine,
            .troops_per_record = cost.*,
            .attack_offsets = attack_offsets,
            .lifecycle = flow.kind,
            .scenario_content_sha256 = sc_out.content_sha256,
            .policy = if (flow.kind == .scripted) "source-timed scripted completion" else "shared team command engine with nine-cell ordinary matrix and five special families",
        };
    }
    const buildPacket = struct {
        fn build(
            roster: []const Leader,
            c: [source.selector_count]u16,
            sc: [source.selector_count]Scenario,
            v: [source.selector_count]Variant,
            sha_hex: []const u8,
        ) @TypeOf(.{
            .schema = "suikoden-war-rules/4",
            .id = "war_scenarios",
            .target = "Suikoden I US v1.1 SLUS_002.92",
            .selector_contract = "MAIN 0x8016F258 and loader 0x80125E5C select exactly nine overlays; WAR1.BIN is excluded.",
            .leader_contract = .{
                .record_bytes = combatant_stride,
                .record_count = leader_count,
                .fields = "108 combatant stat records: four stat bytes plus u16 troop contribution; 36 three-member team rows are at combatant_table+0x288",
                .command_binding = "0x80014F24 filters teams by first recruited member category; 0x8001AA30 evaluates team strength; 0x8001B610 resolves the exported 3x3 action matrix.",
                .leaders = roster,
            },
            .state_contract = .{
                .names = state_names,
                .record = "28-byte source records with named position/target/velocity/state/counter; runtime pointers are not persisted",
            },
            .rng_contract = "Caller-owned source rand inputs in original consumption order; reject invalid commands before any draw.",
            .casualty_contract = "Each overlay converts nonzero troop loss to floor(loss/troops_per_record)+1 records with u8 wrapping. GARA 0x80018478 computes max(0,(previous-current)*initial_troops/previous), with previous==0 returning initial_troops. Scripted noncombat results force zero casualties.",
            .ordinary_contract = ordinary_contract,
            .special_contract = special_contract,
            .troops_per_record = c,
            .scenarios = sc,
            .variant_matrix = v,
            .content_sha256 = sha_hex,
        }) {
            return .{
                .schema = "suikoden-war-rules/4",
                .id = "war_scenarios",
                .target = "Suikoden I US v1.1 SLUS_002.92",
                .selector_contract = "MAIN 0x8016F258 and loader 0x80125E5C select exactly nine overlays; WAR1.BIN is excluded.",
                .leader_contract = .{
                    .record_bytes = combatant_stride,
                    .record_count = leader_count,
                    .fields = "108 combatant stat records: four stat bytes plus u16 troop contribution; 36 three-member team rows are at combatant_table+0x288",
                    .command_binding = "0x80014F24 filters teams by first recruited member category; 0x8001AA30 evaluates team strength; 0x8001B610 resolves the exported 3x3 action matrix.",
                    .leaders = roster,
                },
                .state_contract = .{
                    .names = state_names,
                    .record = "28-byte source records with named position/target/velocity/state/counter; runtime pointers are not persisted",
                },
                .rng_contract = "Caller-owned source rand inputs in original consumption order; reject invalid commands before any draw.",
                .casualty_contract = "Each overlay converts nonzero troop loss to floor(loss/troops_per_record)+1 records with u8 wrapping. GARA 0x80018478 computes max(0,(previous-current)*initial_troops/previous), with previous==0 returning initial_troops. Scripted noncombat results force zero casualties.",
                .ordinary_contract = ordinary_contract,
                .special_contract = special_contract,
                .troops_per_record = c,
                .scenarios = sc,
                .variant_matrix = v,
                .content_sha256 = sha_hex,
            };
        }
    }.build;
    const unsigned = try zon.stringifyAlloc(allocator, buildPacket(garan_roster, costs, scenarios, variants, ""));
    defer allocator.free(unsigned);
    const digest = try zon.sha256HexAlloc(allocator, unsigned);
    return zon.stringifyAlloc(allocator, buildPacket(garan_roster, costs, scenarios, variants, digest));
}

test "war casualty divisor must occur on both sides and be unique" {
    var raw: [0x857C]u8 = @splat(0);
    const words = .{
        .{ 0, 0x3083FFFF },    .{ 4, 0x14600008 },    .{ 8, 0x3402012C },
        .{ 0x28, 0x0062001B }, .{ 0x58, 0x14600008 }, .{ 0x5C, 0x3402012C },
        .{ 0x7C, 0x0062001B },
    };
    inline for (words) |w| std.mem.writeInt(u32, raw[0x8000 + w[0] ..][0..4], w[1], .little);
    try std.testing.expectEqual(Loss{ .routine = 0x80018000, .troops_per_record = 300 }, try recordLoss(&raw, .north_america_1_1));
    @memcpy(raw[0x8120..][0..0x80], raw[0x8000..][0..0x80]);
    try std.testing.expectError(error.UnresolvedWarRecordDivisor, recordLoss(&raw, .north_america_1_1));
    raw[0x8120] = 0;
    raw[0x805C] = 0;
    try std.testing.expectError(error.UnresolvedWarRecordDivisor, recordLoss(&raw, .north_america_1_1));
}
