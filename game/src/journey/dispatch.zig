//! Explicit modal-priority policy and mode dispatch for journey simulation ticks.
const std = @import("std");
const battle = @import("battle");
const battle_flow = @import("journey_battle");
const field = @import("field");
const pause = @import("pause_menu");
const roster = @import("journey_roster");
const s2_event_runtime = @import("s2_event_runtime");
const journey = @import("journey.zig");
const exploration = @import("exploration.zig");
const events_host = @import("events_host.zig");
const modes = @import("modes.zig");

/// Priority order when overlapping modal or traversal states could otherwise compete:
/// 1. `teleport` — active teleport menu swallows navigation/confirm before gameplay.
/// 2. `side_game` — cup/card minigames run exclusively until exited.
/// 3. `item_overload` — forced item-overload disposal blocks movement/events.
/// 4. `pending_field_music` — field event waits until the host completes requested BGM swap/fade.
/// 5. `auto_travel` / 6. `boat_travel` — active crossings override free exploration.
/// 7. `dice` / 8. `party_selection` — the active modal owns the frame until its field handoff completes.
/// 9. `field_menu` — open pause menu without an owning field event bypasses room-event admission.
/// 10. `world_or_event` — normal room event admission and mode-specific `tickCore`.
pub const ModalOwner = enum {
    teleport,
    side_game,
    item_overload,
    pending_field_music,
    auto_travel,
    boat_travel,
    dice,
    party_selection,
    field_menu,
    world_or_event,
};

pub fn modalOwner(state: *const journey.State, input: pause.Input) ModalOwner {
    if (state.teleport_session != null) return .teleport;
    if (state.side_game != null) return .side_game;
    if (state.item_overload != null) return .item_overload;
    if (state.pendingFieldMusic() != null) return .pending_field_music;
    if (state.auto_travel != null) return .auto_travel;
    if (exploration.shouldTickBoat(state, input)) return .boat_travel;
    if (state.dice_game != null) return .dice;
    if (state.party_selection != null) return .party_selection;
    if (state.field_event == null and state.menu.phase != .closed) return .field_menu;
    return .world_or_event;
}

pub const SimulationInput = struct {
    menu: pause.Input = .{},
    combat: battle.Input = .{},
    dice: journey.dice.Entry.Controls = .{},
    dice_music_ready: ?journey.dice.MusicRequest = null,
    party: ?journey.party_selection.selector.Sampler.Sample = null,
};

pub const SimulationStep = struct {
    crossing: exploration.CrossingUpdate = .none,
    menu_effect: pause.Effect = .none,
    dice_audio: journey.dice.AudioEvents = .{},
    field_music: ?field.game_state.event_runtime.FieldMusic = null,
    sounds: journey.TickSounds = .{},
};

/// Dice advances on the tick that acknowledges its requested load.
pub fn preTickDiceMusic(state: *const journey.State, input: pause.Input) ?journey.dice.MusicRequest {
    if (state.dice_game == null or modalOwner(state, input) != .dice) return null;
    return journey.dice.pendingMusic(state);
}

pub noinline fn advanceSimulation(state: *journey.State, frame: SimulationInput) !SimulationStep {
    var step = try advanceMode(state, frame);
    // Field music can be acknowledged after the tick that issues the request.
    step.field_music = state.pendingFieldMusic();
    if (state.mode != .game_over) step.sounds = state.takeTickSounds();
    return step;
}

pub fn advanceMode(state: *journey.State, frame: SimulationInput) !SimulationStep {
    const input = frame.menu;
    const combat_input = frame.combat;
    const owner = modalOwner(state, input);
    if (owner != .dice and frame.dice_music_ready != null) return error.UnexpectedDiceMusicAcknowledgment;
    switch (owner) {
        .teleport => {
            try exploration.tickTeleport(state, input);
            return .{};
        },
        .side_game => {
            try journey.side_games.tick(state, input);
            state.elapsed_ticks +|= 1;
            return .{};
        },
        .item_overload => {
            try journey.overload.tick(state, input);
            state.elapsed_ticks +|= 1;
            return .{};
        },
        .pending_field_music => return .{},
        .auto_travel => return .{ .crossing = try exploration.tickAutomaticTravel(state) },
        .boat_travel => return .{ .crossing = try exploration.tickBoat(state, input.field.direction) },
        .dice => return .{ .dice_audio = try journey.dice.advanceFrame(state, input, frame.dice, frame.dice_music_ready) },
        .party_selection => {
            try journey.party_selection.advanceFrame(state, frame.party);
            return .{};
        },
        .field_menu => return .{ .menu_effect = try tickCore(state, input, combat_input) },
        .world_or_event => return .{ .menu_effect = try tickWorldOrEvent(state, input, combat_input) },
    }
}

fn tickWorldOrEvent(state: *journey.State, input: pause.Input, combat_input: battle.Input) !pause.Effect {
    try events_host.initializeRoomVisit(state);
    if (state.mode == .field and state.menu.phase == .closed and state.field_state.dialogue == null) {
        if (state.s2_vm) |*vm| {
            vm.tick(.{
                .hero_x = state.field_state.x,
                .hero_y = state.field_state.y,
                .hero_facing = state.field_state.facing,
                .direction = input.field.direction,
                .action = input.field.action,
                .cancel = input.field.cancel,
                .scene_ticks = state.field_state.scene_ticks,
            });
            if (vm.takeWarp()) |warp| {
                if (state.package.roomIndex(warp.room_id)) |dest_idx| {
                    state.field_state.enterRoom(dest_idx, .{ .x = warp.x, .y = warp.y });
                    if (warp.facing) |facing| state.field_state.facing = facing;
                    try exploration.onRoomChange(state, false);
                    return .none;
                }
            }
            if (vm.takeBgm()) |bgm_id| {
                state.s2_bgm_override = if (bgm_id == 0) null else bgm_id;
            }
            if (vm.takePartyChange()) |change| {
                if (change.join) {
                    applyS2PartyJoin(state, change.char_id);
                } else {
                    applyS2PartyLeave(state, change.char_id);
                }
                _ = vm.takePartyJoin();
            } else if (vm.takePartyJoin()) |char_id| {
                applyS2PartyJoin(state, char_id);
            }
            if (vm.takeService()) |svc| {
                return handleS2Service(state, svc);
            }
            if (vm.takeBattle()) |battle_id| {
                if (startS2Battle(state, battle_id)) return .none;
            }
            if (vm.hasActiveModal()) {
                state.field_state.scene_ticks +%= 1;
                state.elapsed_ticks +|= 1;
                return .none;
            }
        }
    }
    const consumed_action = try events_host.admitRoomEvent(state, input.field, .all);
    const owner = state.field_event orelse {
        if (exploration.handleReadyFieldEncounter(state)) return .none;
        const visit = state.field_state.room_entries;
        const exploring = state.mode == .field and state.field_state.dialogue == null and state.field_state.rest_ticks == 0;
        const effect = try tickCore(state, input, combat_input);
        if (exploring and state.mode == .field and state.menu.phase == .closed and state.field_event == null and
            state.field_state.room_entries == visit and state.field_state.dialogue == null and state.field_state.rest_ticks == 0)
            try events_host.tickFieldResidents(state);
        if (state.mode == .field and state.menu.phase == .closed) if (state.field_state.wheel_state) |*wheel| wheel.advance();
        return effect;
    };
    if (state.mode != .field) {
        const effect = try tickCore(state, input, combat_input);
        if (state.scripted_battle) |active| if (active.confirmed != null) {
            try events_host.resumeScriptedBattle(state, owner.session, owner.binding.*);
        };
        return effect;
    }
    if (owner.session.ordinary_actors) |*actors| {
        const hero = owner.session.hero;
        @import("field_events").BattleRooms.eventProximityMovement(actors, owner.binding.*, state.package.rooms[state.field_state.room], &state.field_state, .{ .x = hero.x, .y = hero.y }, state.combat.random.random());
    }
    return events_host.tickActiveFieldEvent(state, owner, input, consumed_action);
}

fn tickCore(state: *journey.State, input: pause.Input, combat_input: battle.Input) !pause.Effect {
    if (state.mode == .game_over) return .none;
    if (state.mode != .field or state.menu.phase == .closed) state.elapsed_ticks +|= 1;
    state.bind();

    return switch (state.mode) {
        .game_over => .none,
        .duel => blk: {
            try modes.tickDuel(state, combat_input.up, combat_input.down, combat_input.confirm);
            break :blk .none;
        },
        .ending => blk: {
            try modes.tickEnding(state, combat_input.up, combat_input.down, combat_input.confirm);
            break :blk .none;
        },
        .war => blk: {
            try modes.tickWar(state, .{
                .up = input.field.menu_direction == .up,
                .down = input.field.menu_direction == .down,
                .left = input.left,
                .right = input.right,
                .confirm = combat_input.confirm,
                .cancel = combat_input.cancel,
            });
            break :blk .none;
        },
        .defeat => blk: {
            modes.tickDefeat(state, combat_input);
            break :blk .none;
        },
        .battle => blk: {
            modes.tickBattle(state, combat_input);
            break :blk .none;
        },
        .field => exploration.tickFieldExploration(state, input),
    };
}

fn s2ProfileIdForCharId(char_id: u16) ?[]const u8 {
    return switch (char_id) {
        1 => "hero",
        80 => "jowy",
        47 => "nanami",
        74 => "viktor",
        2 => "flik",
        else => null,
    };
}

fn applyS2PartyJoin(state: *journey.State, char_id: u16) void {
    const party = state.combat.progress.party;
    if (party.len >= 6) return;
    const wanted_id = s2ProfileIdForCharId(char_id);
    if (wanted_id) |id| {
        if (state.party_catalog) |cat| {
            if (roster.preparePartyJoin(state, cat, state.party_bindings, id)) |plan| {
                roster.commitPartyJoin(state, plan);
                return;
            } else |_| {}
        }
    }
    const profile_opt: ?battle.Profile = blk: {
        if (wanted_id) |id| {
            for (state.combat.content.party) |p| {
                if (std.mem.eql(u8, p.id, id)) break :blk p;
            }
        }
        // Fallback: pick first S2 party profile in `combat.content.party` not yet in the active party.
        for (state.combat.content.party) |p| {
            var present = false;
            for (party.items()) |m| {
                if (std.mem.eql(u8, m.id, p.id)) {
                    present = true;
                    break;
                }
            }
            if (!present) break :blk p;
        }
        break :blk null;
    };
    const profile = profile_opt orelse return;
    for (party.items()) |m| if (std.mem.eql(u8, m.id, profile.id)) return;
    const reserves = state.roster.reserveCount();
    const slot_idx: usize = party.len + reserves;
    if (slot_idx >= journey.roster_capacity) return;
    const slot: field.game_state.Party.Slot = @intCast(slot_idx);
    const owned: battle.OwnedMember = .{
        .member = .{
            .id = profile.id,
            .name = profile.name,
            .hp = profile.max_hp,
            .max_hp = profile.max_hp,
            .status = .healthy,
            .rune_charges = .{ 0, 0, 0, 0 },
            .max_rune_charges = .{ 0, 0, 0, 0 },
        },
        .level = profile.level,
        .experience = 0,
        .stats = profile.stats,
        .weapon_level = 1,
        .loadout = .{},
        .rune = null,
    };
    roster.commitPartyJoin(state, .{
        .slot = slot,
        .origin = .{ .recruit = battle.OwnedCharacter.fromOwned(owned) },
    });
}

fn applyS2PartyLeave(state: *journey.State, char_id: u16) void {
    const id = s2ProfileIdForCharId(char_id) orelse return;
    if (std.mem.eql(u8, id, "hero")) return;
    const leave = roster.preparePartyLeave(state, id) catch return;
    roster.commitPartyLeave(state, leave);
}

fn handleS2Service(state: *journey.State, svc: s2_event_runtime.ServiceRequest) pause.Effect {
    switch (svc.kind) {
        .inn => {
            for (0..state.field_state.progress.party.len) |i| {
                const member = state.field_state.progress.party.at(i);
                member.hp = member.max_hp;
                member.rune_charges = member.max_rune_charges;
                member.status = .healthy;
            }
            state.field_state.rest_ticks = 60;
            state.syncProgressFromField();
            return .none;
        },
        .item_shop, .armor_shop, .blacksmith, .rune_master, .appraisal, .warehouse, .save_point => {
            const facility: field.game_state.event_runtime.FieldService = switch (svc.kind) {
                .item_shop, .armor_shop => .shop,
                .blacksmith => .blacksmith,
                .rune_master => .rune_master,
                .appraisal => .appraisal,
                .warehouse => .storage,
                .save_point, .inn => .save_point,
            };
            state.field_state.pending_service = .{ .kind = facility, .id = @truncate(svc.id) };
            const effect = state.menu.tickWithArrival(state.package, &state.field_state, .{}, .immediate);
            state.syncProgressFromField();
            return effect;
        },
    }
}

fn startS2Battle(state: *journey.State, battle_id: u16) bool {
    const encounters = state.combat.content.encounters;
    if (encounters.len == 0) return false;
    var enc_idx: usize = @as(usize, battle_id) % encounters.len;
    var id_buf: [32]u8 = undefined;
    const named = std.fmt.bufPrint(&id_buf, "s2_enc_{d}", .{battle_id}) catch "";
    for (encounters, 0..) |enc, i| {
        if (std.mem.eql(u8, enc.id, named)) {
            enc_idx = i;
            break;
        }
    }
    battle_flow.beginCombat(state, enc_idx) catch |err| {
        std.log.warn("S2 scripted battle {d} could not start: {s}", .{ battle_id, @errorName(err) });
        return false;
    };
    return true;
}
