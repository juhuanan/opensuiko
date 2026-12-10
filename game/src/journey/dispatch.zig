//! Explicit modal-priority policy and mode dispatch for journey simulation ticks.
const battle = @import("battle");
const field = @import("field");
const pause = @import("pause_menu");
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
