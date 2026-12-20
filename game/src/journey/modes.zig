//! Duel, war, ending, and battle mode lifecycle & update handlers for journey.State.
const std = @import("std");
const battle_flow = @import("journey_battle");
const roster = @import("journey_roster");
const party_session = @import("party_session");
const battle = @import("battle");
const duel = @import("duel");
const war = @import("war");
const war_session = @import("war_session");
const war_scenarios_data = @import("war_scenarios_data");
const endings = @import("endings");
const ending_data = @import("ending_data");
const journey = @import("journey.zig");
const exploration = @import("exploration.zig");
const s2_battle_bridge = @import("s2_battle_bridge.zig");

pub fn deinitActiveModes(state: *journey.State) void {
    if (state.active_duel) |*active| {
        if (active.parsed) |parsed| parsed.deinit();
        state.active_duel = null;
    }
    if (state.active_war) |*active| {
        active.session.deinit();
        if (active.parsed) |parsed| parsed.deinit();
        state.active_war = null;
    }
    state.s2.active_war = null;
    if (state.active_ending) |*active| {
        active.parsed.deinit();
        state.active_ending = null;
    }
    state.active_movie = null;
    state.s2.minigame = null;
    state.s2.naming = null;
    state.s2.teleport = null;
}

pub fn startDuelById(state: *journey.State, allocator: std.mem.Allocator, duel_id: []const u8) !void {
    if (state.mode != .field or state.active_duel != null or state.active_war != null or state.s2.active_war != null or state.active_ending != null) return error.GameBusy;
    const player = blk: {
        const target_id = if (std.mem.eql(u8, duel_id, "pahn_teo")) "pahn" else "hero";
        for (state.combat.progress.party.items(), 0..) |member, index| {
            if (std.mem.eql(u8, member.id, target_id)) break :blk duelFighter(member.*, state.combat.stats(index));
        }
        for (state.roster.reserves) |entry| if (entry) |slot| {
            const record = state.combat.reserveMember(slot);
            const owned = record.owned;
            if (!std.mem.eql(u8, owned.member.id, target_id)) continue;
            break :blk duelFighter(owned.member, battle.equippedStats(state.combat.content, owned, party_session.weaponAugment(record.extra)));
        };
        break :blk duel.FighterState{ .maximum_hp = 240, .hp = 240, .attack = 160, .defense = 80 };
    };
    const seed: u32 = @max(@as(u32, 1), @as(u32, @truncate(state.elapsed_ticks +% 1)));
    try startDuelWithOpponent(state, allocator, duel_id, player, null, .{ .bios_state = seed });
}

fn duelFighter(member: battle.Member, stats: battle.Stats) duel.FighterState {
    const maximum_hp: i32 = @max(@as(i32, member.max_hp), 1);
    return .{ .maximum_hp = maximum_hp, .hp = std.math.clamp(@as(i32, member.hp), 1, maximum_hp), .attack = stats.attack, .defense = stats.defense };
}

pub fn startDuel(state: *journey.State, allocator: std.mem.Allocator, duel_id: []const u8, fighters: [2]duel.FighterState, random: duel.Random) !void {
    try startDuelWithOpponent(state, allocator, duel_id, fighters[0], fighters[1], random);
}

fn startDuelWithOpponent(state: *journey.State, allocator: std.mem.Allocator, duel_id: []const u8, player: duel.FighterState, opponent: ?duel.FighterState, random: duel.Random) !void {
    if (state.mode != .field or state.active_duel != null or state.active_war != null or state.s2.active_war != null or state.active_ending != null) return error.GameBusy;
    var parsed = try duel.load(allocator, duel.content_zon);
    errdefer parsed.deinit();
    const entry = duel.findDuel(&parsed.value, duel_id) orelse return error.UnknownDuel;
    const initial_opponent = opponent orelse entry.initial_opponent orelse return error.InvalidDuelContent;
    const duel_state = try duel.State.init(&parsed.value, duel_id, .{ player, initial_opponent }, random);
    state.active_duel = .{ .parsed = parsed, .state = duel_state };
    state.mode = .duel;
    state.field_state.walking = false;
    state.field_state.action_pending = false;
}

pub fn startS2Duel(
    state: *journey.State,
    program: ?duel.s2.Program,
    names: [2][]const u8,
    fighters: [2]duel.FighterState,
    random: duel.Random,
) !void {
    if (state.mode != .field or state.active_duel != null or state.active_war != null or state.s2.active_war != null or state.active_ending != null) return error.GameBusy;
    const duel_state = try duel.State.initS2(program, names, fighters, random);
    state.active_duel = .{ .parsed = null, .state = duel_state };
    state.mode = .duel;
    state.field_state.walking = false;
    state.field_state.action_pending = false;
}

pub fn chooseDuelCommand(state: *journey.State, command: duel.Command) !void {
    if (state.mode != .duel) return error.NotInDuel;
    const active = &(state.active_duel orelse return error.NotInDuel);
    try active.state.choose(command);
}

pub fn tickDuel(state: *journey.State, up: bool, down: bool, confirm: bool) !void {
    if (state.mode != .duel) return error.NotInDuel;
    const active = &(state.active_duel orelse return error.NotInDuel);
    switch (active.state.phase) {
        .choosing => {
            if (up) try active.state.moveSelection(-1) else if (down) try active.state.moveSelection(1);
            if (confirm) try active.state.confirm();
        },
        .finished => if (confirm) {
            const outcome = active.state.outcome orelse .defeat;
            const won = outcome == .victory;
            if (state.scripted_battle) |*scripted| {
                if (std.mem.eql(u8, scripted.request.id, "duel:pahn_teo")) {
                    const bit: u8 = if (won) 1 else 2;
                    state.recordPahnDuel(bit);
                }
                if (won or state.defeatContinuesScene() or !state.defeatEndsRun()) {
                    scripted.confirmed = if (!won and state.defeatContinuesScene()) .defeat else .victory;
                    return;
                }
                if (active.parsed) |parsed| parsed.deinit();
                state.active_duel = null;
                state.checkpoint = null;
                state.field_event = null;
                state.scripted_battle = null;
                state.mode = .game_over;
                return;
            }
            const s2_continues_on_loss = if (active.state.s2_program) |prog| prog.round_end.extra != .none else false;
            if (active.parsed) |parsed| parsed.deinit();
            state.active_duel = null;
            if (state.s2.vm) |*vm| {
                vm.last_choice = if (won) 0 else 1;
                vm.pending_battle = null;
            }
            state.mode = if (won or s2_continues_on_loss) .field else .defeat;
        },
        else => try active.state.tick(),
    }
}

pub fn startEnding(state: *journey.State, allocator: std.mem.Allocator) !void {
    if (state.mode != .field or state.active_duel != null or state.active_war != null or state.s2.active_war != null or state.active_ending != null) return error.GameBusy;
    var parsed = try endings.openZon(allocator, ending_data.zon);
    errdefer parsed.deinit();
    var recruit_flags: [108]u8 = @splat(0);
    if (state.s2.vm) |*vm| {
        recruit_flags = vm.tabletFlags();
    } else if (state.field_state.progress.story.scenario) |story| {
        recruit_flags = roster.recruitFlags(story);
    }
    recruit_flags[8] |= 1;
    const census = try endings.census(parsed.value, &recruit_flags);
    state.active_ending = .{ .parsed = parsed, .census = census, .recruit_flags = recruit_flags };
    state.mode = .ending;
    state.field_state.walking = false;
    state.field_state.action_pending = false;
}

pub fn tickEnding(state: *journey.State, up: bool, down: bool, confirm: bool) !void {
    if (state.mode != .ending) return error.NotInEnding;
    const active = &(state.active_ending orelse return error.NotInEnding);
    const total_phases = active.parsed.value.bounded_ending.main_ending_phases;
    if (active.phase_index < total_phases) {
        if (confirm) active.phase_index += 1;
        return;
    }
    const total_entries: u16 = @intCast(active.parsed.value.entries.len);
    if (up and active.entry_cursor > 0) active.entry_cursor -= 1;
    if (down and active.entry_cursor + 8 < total_entries) active.entry_cursor += 1;
    if (confirm) {
        if (state.scripted_battle) |*scripted| {
            scripted.confirmed = .victory;
            return;
        }
        active.parsed.deinit();
        state.active_ending = null;
        state.mode = .field;
    }
}

pub fn startWar(state: *journey.State, allocator: std.mem.Allocator, entry: war_session.Entry) !void {
    if (state.mode != .field or state.active_duel != null or state.active_war != null or state.s2.active_war != null) return error.GameBusy;
    const session = try war_session.Session.init(allocator, entry);
    state.active_war = .{ .session = session };
    state.mode = .war;
    state.field_state.walking = false;
    state.field_state.action_pending = false;
}

pub fn startS2War(state: *journey.State, session: war.s2.Session) !void {
    if (state.mode != .field or state.active_duel != null or state.active_war != null or state.s2.active_war != null or state.active_ending != null) return error.GameBusy;
    state.s2.active_war = session;
    state.mode = .war;
    state.field_state.walking = false;
    state.field_state.action_pending = false;
}

pub fn startWarBySelector(state: *journey.State, allocator: std.mem.Allocator, selector: u8, rng_state: u32) !void {
    if (state.mode != .field or state.active_duel != null or state.active_war != null or state.s2.active_war != null) return error.GameBusy;
    const parsed = try war.load(allocator, war_scenarios_data.zon);
    errdefer parsed.deinit();
    if (parsed.value.scenarios.len == 0) return error.UnknownWarScenario;
    const scenario = parsed.value.scenarios[selector % parsed.value.scenarios.len];
    const session = try war_session.Session.init(allocator, .{ .scenario = scenario, .rng = .{ .state = rng_state } });
    state.active_war = .{ .session = session, .parsed = parsed };
    state.mode = .war;
    state.field_state.walking = false;
    state.field_state.action_pending = false;
}

pub fn startWarById(state: *journey.State, allocator: std.mem.Allocator, scenario_id: []const u8, rng_state: u32) !void {
    if (state.mode != .field or state.active_duel != null or state.active_war != null or state.s2.active_war != null) return error.GameBusy;
    const parsed = try war.load(allocator, war_scenarios_data.zon);
    errdefer parsed.deinit();
    const scenario = for (parsed.value.scenarios) |row| {
        if (std.mem.eql(u8, row.id, scenario_id)) break row;
    } else return error.UnknownWarScenario;
    const session = try war_session.Session.init(allocator, .{ .scenario = scenario, .rng = .{ .state = rng_state } });
    state.active_war = .{ .session = session, .parsed = parsed };
    state.mode = .war;
    state.field_state.walking = false;
    state.field_state.action_pending = false;
}

fn applyS2WarReturnWarp(state: *journey.State, maybe_return: anytype) !void {
    if (maybe_return) |wr| if (state.s2.vm) |vm| {
        for (vm.packet.rooms) |room| {
            if (room.region == wr.region and room.area == wr.area and room.scene_index == wr.scene) {
                if (state.package.roomIndex(room.room_id)) |dest_idx| {
                    const dest_room = state.package.rooms[dest_idx];
                    const max_x = @max(@as(i32, 0), dest_room.width - 16);
                    const max_y = @max(@as(i32, 0), dest_room.height - 16);
                    state.field_state.enterRoom(dest_idx, .{
                        .x = std.math.clamp(@as(i32, wr.hx) * 16, 0, max_x),
                        .y = std.math.clamp(@as(i32, wr.hy) * 16, 0, max_y),
                    });
                    try exploration.onRoomChange(state, false);
                }
                break;
            }
        }
    };
}

pub fn tickWar(state: *journey.State, input: war_session.Input) !void {
    if (state.mode != .war) return error.NotInWar;
    if (state.s2.active_war) |*s2_war| {
        if (s2_war.phase == .result) {
            if (input.confirm) {
                const won = s2_war.outcome == .side0_victory;
                const scripted_retreat_continues = s2_war.outcome == .forced_defeat and (s2_war.selector == 1 or s2_war.selector == 2 or s2_war.selector == 4 or s2_war.selector == 5);
                const war_return = if (state.s2.vm) |*vm|
                    if (vm.pending_battle) |pb| pb.site.war_return else null
                else
                    null;
                if (state.s2.vm) |*vm| {
                    vm.last_choice = if (won) 0 else 1;
                    vm.pending_battle = null;
                }
                state.s2.active_war = null;
                const return_to_field = won or (scripted_retreat_continues and war_return != null);
                state.mode = if (return_to_field) .field else .defeat;
                if (return_to_field) try applyS2WarReturnWarp(state, war_return);
            }
            return;
        }
        s2_war.update(.{
            .up = input.up,
            .down = input.down,
            .left = input.left,
            .right = input.right,
            .confirm = input.confirm,
            .cancel = input.cancel,
        });
        return;
    }
    const active = &(state.active_war orelse return error.NotInWar);
    if (active.session.engine.phase == .result) {
        if (input.confirm) {
            const result = active.session.engine.result orelse return error.InvalidWarState;
            const won = result.outcome != .forced_defeat and result.outcome != .side1_victory;
            if (state.scripted_battle) |*scripted| {
                if (won or state.defeatContinuesScene()) {
                    scripted.confirmed = if (won) .victory else .defeat;
                    return;
                }
                active.session.deinit();
                if (active.parsed) |parsed| parsed.deinit();
                state.active_war = null;
                state.checkpoint = null;
                state.field_event = null;
                state.scripted_battle = null;
                state.mode = .game_over;
                return;
            }
            const war_return = if (state.s2.vm) |*vm|
                if (vm.pending_battle) |pb| pb.site.war_return else null
            else
                null;
            if (state.s2.vm) |*vm| vm.pending_battle = null;
            active.session.deinit();
            if (active.parsed) |parsed| parsed.deinit();
            state.active_war = null;
            state.mode = if (won) .field else .defeat;
            if (won) try applyS2WarReturnWarp(state, war_return);
        }
        return;
    }
    try active.session.update(input);
}

pub fn tickDefeat(state: *journey.State, combat_input: battle.Input) void {
    if (state.combat.hasDepartureFlights()) {
        state.combat.advanceDefeatDeparture();
    } else if (combat_input.confirm) {
        if (state.defeatContinuesScene()) {
            state.scripted_battle.?.confirmed = .defeat;
        } else if (state.defeatEndsRun() or state.checkpoint == null) {
            state.mode = .game_over;
            state.checkpoint = null;
            state.field_event = null;
            state.scripted_battle = null;
        } else battle_flow.retryCombat(state) catch {
            state.mode = .game_over;
            state.checkpoint = null;
            state.field_event = null;
            state.scripted_battle = null;
        };
    }
}

pub fn tickBattle(state: *journey.State, combat_input: battle.Input) void {
    s2_battle_bridge.promoteBackRowIfFrontCleared(state);
    if (state.scripted_battle) |active| if (active.confirmed != null) return;
    const result: ?journey.ScriptedBattleResult = if (combat_input.confirm) switch (state.combat.phase) {
        .victory => if (state.combat.rewardReady()) .victory else null,
        .escaped => .escape,
        else => null,
    } else null;
    if (result) |outcome| {
        if (state.scripted_battle) |*active| active.confirmed = outcome else battle_flow.returnFromBattle(state, outcome == .victory);
    } else {
        var action = combat_input;
        if (state.scripted_battle != null) action.restart = false;
        // Field encounters leave through Run/Let go, rather than the isolated trial's quit menu.
        if (state.combat.phase == .battle_menu) action.cancel = false;
        state.combat.tick(action);
        if (state.combat.phase == .defeat) state.mode = .defeat;
    }
}
