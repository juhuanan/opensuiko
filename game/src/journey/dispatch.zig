//! Explicit modal-priority policy and mode dispatch for journey simulation ticks.
const std = @import("std");
const battle = @import("battle");
const field = @import("field");
const pause = @import("pause_menu");
const roster = @import("journey_roster");
const s2_event_runtime = @import("s2_event_runtime");
const journey = @import("journey.zig");
const exploration = @import("exploration.zig");
const events_host = @import("events_host.zig");
const modes = @import("modes.zig");
const s2_battle_bridge = @import("s2_battle_bridge.zig");
const s2_program_stage = @import("s2_program_stage.zig");
const s2_services = @import("s2_services.zig");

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
    movie,
    s2_naming,
    teleport,
    side_game,
    s2_minigame,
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
    if (state.active_movie != null) return .movie;
    if (state.s2.naming != null) return .s2_naming;
    if (state.teleport_session != null or state.s2.teleport != null) return .teleport;
    if (state.side_game != null) return .side_game;
    if (state.s2.minigame != null) return .s2_minigame;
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
    /// Explicit source diagnostic only, never supplied by normal UI. A
    /// caller may lend its actual BIOS stream, not S1 random or a value tape.
    s2_level_draws: ?*battle.systems.Draws = null,
    s2_formation_draw: ?struct {
        vm: *const s2_event_runtime.State,
        site: s2_event_runtime.BattleSite,
        cursor: *battle.systems.Draws,
    } = null,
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
    // Another mode can reuse the native overlay banks without a room warp.
    const ordinary = owner == .world_or_event and state.mode == .field and state.menu.phase == .closed and state.field_event == null and state.field_state.dialogue == null;
    if (!ordinary) if (state.s2.vm) |*vm| {
        vm.expirePartyArgs();
        // Other engines (including a field menu or party selection) do not
        // supply independent observations of the two native guest slots.
        vm.invalidatePartyOrigin();
        if (state.s2.growth) |*session| session.invalidate();
    };
    if (state.mode != .field) {
        if (state.s2.program_stage) |*driver| driver.revoke();
    }
    if (owner != .dice and frame.dice_music_ready != null) return error.UnexpectedDiceMusicAcknowledgment;
    switch (owner) {
        .movie => {
            if (state.active_movie) |*mv| {
                mv.tick +|= 1;
                if (input.field.action or input.field.cancel or combat_input.confirm or combat_input.cancel or mv.tick >= mv.max_ticks) {
                    state.active_movie = null;
                }
            }
            return .{};
        },
        .s2_naming => {
            if (state.s2.naming) |*prompt| {
                if (input.erase) prompt.backspace();
                if (input.text.len > 0) prompt.appendText(input.text);
                if (input.field.cancel) {
                    state.s2.naming = null;
                } else if (input.field.action) {
                    const name = prompt.slice();
                    if (name.len > 0) {
                        if (state.s2.vm) |*vm| switch (prompt.kind) {
                            .castle => vm.setCastleName(name),
                            .army => vm.setArmyName(name),
                            .hero_alias => vm.setUndercoverAliases(name, vm.nanamiAlias()),
                            .nanami_alias => vm.setUndercoverAliases(vm.heroAlias(), name),
                        };
                        state.s2.naming = null;
                    }
                }
            }
            state.elapsed_ticks +|= 1;
            return .{};
        },
        .teleport => {
            if (state.s2.teleport) |*menu| {
                if (input.field.cancel) {
                    state.s2.teleport = null;
                } else if (input.field.menu_direction == .up) {
                    menu.moveUp();
                } else if (input.field.menu_direction == .down) {
                    menu.moveDown();
                } else if (input.field.action) {
                    const dest = menu.selected();
                    if (state.package.roomIndex(dest.room_id)) |dest_idx| {
                        const spawn = s2_services.resolveS2TeleportSpawn(state, dest.room_id, state.package.rooms[dest_idx]);
                        state.field_state.enterRoom(dest_idx, spawn);
                        state.s2.teleport = null;
                        try exploration.onRoomChange(state, false);
                    } else {
                        state.s2.teleport = null;
                    }
                }
                state.elapsed_ticks +|= 1;
                return .{};
            }
            try exploration.tickTeleport(state, input);
            return .{};
        },
        .side_game => {
            try journey.side_games.tick(state, input);
            state.elapsed_ticks +|= 1;
            return .{};
        },
        .s2_minigame => {
            if (state.s2.minigame) |*session| {
                const done = session.tick(.{
                    .direction = input.field.menu_direction orelse input.field.direction,
                    .confirm = input.field.action,
                    .cancel = input.field.cancel,
                });
                if (done) |res| {
                    if (res.potch_reward > 0) {
                        state.field_state.progress.money = @min(@as(u32, 999_999), state.field_state.progress.money +| res.potch_reward);
                    }
                    if (state.s2.vm) |*vm| {
                        vm.last_choice = if (res.won) 0 else 1;
                    }
                    state.s2.minigame = null;
                    state.syncProgressFromField();
                }
            }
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
        .field_menu => {
            const effect = try tickCore(state, input, combat_input);
            switch (effect) {
                .s2_rename_castle => {
                    state.menu.phase = .closed;
                    state.openS2Naming(.castle);
                    return .{};
                },
                .s2_rename_army => {
                    state.menu.phase = .closed;
                    state.openS2Naming(.army);
                    return .{};
                },
                .s2_open_tablet => {
                    var flags: [108]u8 = @splat(0);
                    if (state.s2.vm) |*vm| {
                        flags = vm.tabletFlags();
                    } else if (state.field_state.progress.story.scenario) |story| {
                        flags = story.recruit_flags;
                    }
                    flags[8] |= 1;
                    state.menu.tablet_view = pause.tablet.loadView(flags);
                    state.menu.field_facility = null;
                    state.menu.phase = .tablet;
                    return .{};
                },
                else => return .{ .menu_effect = effect },
            }
        },
        .world_or_event => {
            const visit = if (state.mode == .field and state.menu.phase == .closed and state.field_state.dialogue == null and state.s2.vm != null) state.s2.vm.?.room_visit else null;
            const effect = try tickWorldOrEvent(state, frame);
            // Same visit only, after the real event and shared movement owners.
            if (visit) |v| if (state.mode == .field and state.menu.phase == .closed and state.field_state.dialogue == null) {
                if (state.s2.vm) |*vm| {
                    if (vm.packet.camera_pans != null) vm.afterFieldFollow(v, state.s2FollowView());
                    if (ordinary and state.field_event == null and modalOwner(state, input) == .world_or_event)
                        vm.finishPartyArgFrame(v)
                    else
                        vm.expirePartyArgs();
                }
            };
            return .{ .menu_effect = effect };
        },
    }
}

/// Typed Journey host adapter for the S2 event VM: handles level-growth sites
/// and optional staged-program drivers directly without `*anyopaque` vtables.
const FieldVmHost = struct {
    state: *journey.State,
    draws: ?*battle.systems.Draws,
    stage: ?*s2_program_stage.Driver,

    pub fn hasStage(self: FieldVmHost) bool {
        return self.stage != null;
    }

    pub fn applyLevel(
        self: FieldVmHost,
        vm: *const s2_event_runtime.State,
        site: *const s2_event_runtime.program.levels.Site,
    ) anyerror!?s2_event_runtime.program.Bank {
        if (self.state.s2.vm == null or vm != &self.state.s2.vm.?) return error.UnboundS2LevelCustody;
        const session = if (self.state.s2.growth) |*s| s else return error.UnboundS2LevelCustody;
        return session.apply(self.state, vm, site, self.draws);
    }

    pub fn stageDrive(
        self: FieldVmHost,
        vm: *const s2_event_runtime.State,
        fi: u8,
        pc: usize,
        args: [3]u8,
        prior: ?s2_event_runtime.StageToken,
    ) s2_event_runtime.StageStep {
        return if (self.stage) |driver|
            driver.drive(vm, fi, pc, args, prior)
        else
            .{ .held = error.MissingS2StageHost };
    }

    pub fn stageReady(self: FieldVmHost, vm: *const s2_event_runtime.State) bool {
        return if (self.stage) |driver| driver.ready(vm) else false;
    }

    pub fn stageInvalidate(self: FieldVmHost, vm: *const s2_event_runtime.State) void {
        if (self.stage) |driver| driver.invalidate(vm);
    }

    pub fn stageScratch(
        self: FieldVmHost,
        vm: *const s2_event_runtime.State,
        call: *const s2_event_runtime.program.calls.Call,
    ) ?s2_event_runtime.ScratchStage {
        return if (self.stage) |driver| driver.scratchStage(vm, call) else null;
    }
};

fn tickWorldOrEvent(state: *journey.State, frame: SimulationInput) !pause.Effect {
    const input = frame.menu;
    const combat_input = frame.combat;
    try events_host.initializeRoomVisit(state);
    if (state.mode == .field and state.menu.phase == .closed and state.field_state.dialogue == null) {
        if (state.s1_vm) |*vm| {
            vm.tick(.{
                .hero_x = state.field_state.x,
                .hero_y = state.field_state.y,
                .action = input.field.action,
                .cancel = input.field.cancel,
                .scene_ticks = state.field_state.scene_ticks,
                .money = state.field_state.progress.money,
                .party_count = @intCast(state.combat.partyCount()),
            });
            const money_delta = vm.takeMoneyDelta();
            if (money_delta > 0) {
                state.field_state.progress.money +|= @intCast(money_delta);
                state.combat.progress.money = state.field_state.progress.money;
            }
            if (vm.takeWarp()) |warp| {
                if (state.package.roomIndex(warp.room_id)) |dest_idx| {
                    state.field_state.enterRoom(dest_idx, .{ .x = warp.x, .y = warp.y });
                    if (warp.facing) |facing| state.field_state.facing = facing;
                    try exploration.onRoomChange(state, false);
                    return .none;
                }
            }
            if (vm.takeSpecial()) |sp| {
                switch (sp) {
                    .battle => |enc| {
                        if (state.combat.content.encounters.len > 0) {
                            const eidx = enc % state.combat.content.encounters.len;
                            try @import("journey_battle").beginCombat(state, eidx);
                            return .none;
                        }
                    },
                    .duel => |sel| {
                        const duel_id: []const u8 = switch (sel % 3) {
                            0 => "pahn_teo",
                            1 => "shu_kwanda",
                            else => "shu_teo",
                        };
                        const h = state.combat.progress.party.at(0);
                        const st = state.combat.stats(0);
                        const max_hp: i32 = @max(@as(i32, h.max_hp), 1);
                        const hp: i32 = std.math.clamp(@as(i32, h.hp), 1, max_hp);
                        modes.startDuel(state, std.heap.page_allocator, duel_id, .{
                            .{ .maximum_hp = max_hp, .hp = hp, .attack = st.attack, .defense = st.defense },
                            .{ .maximum_hp = max_hp + 40, .hp = max_hp + 40, .attack = st.attack, .defense = st.defense },
                        }, .{ .bios_state = @max(@as(u32, 1), @as(u32, @truncate(state.elapsed_ticks +% 1))) }) catch {};
                        return .none;
                    },
                    .war => |sel| {
                        const seed: u32 = @max(@as(u32, 1), @as(u32, @truncate(state.elapsed_ticks +% 1)));
                        modes.startWarBySelector(state, std.heap.page_allocator, sel, seed) catch {};
                        return .none;
                    },
                    .inn => |cost| {
                        if (state.field_state.progress.money >= cost) {
                            state.field_state.progress.money -= cost;
                            state.combat.progress.money = state.field_state.progress.money;
                            for (0..state.combat.partyCount()) |mi| {
                                const m = state.combat.progress.party.at(mi);
                                m.hp = m.max_hp;
                                m.status = .healthy;
                                m.rune_charges = m.max_rune_charges;
                            }
                            state.commitProgress(state.combat.progress);
                        }
                        return .none;
                    },
                    .ending => {
                        state.startEnding(std.heap.page_allocator) catch {};
                        return .none;
                    },
                }
            }
            if (vm.hasActiveModal()) {
                state.field_state.scene_ticks +%= 1;
                state.elapsed_ticks +|= 1;
                return .none;
            }
        }
        if (state.s2.vm) |*vm| {
            const stage_driver: ?*s2_program_stage.Driver = if (state.s2.program_stage) |*driver| blk: {
                if (vm.current_room != null) {
                    try driver.prepare(&state.package, vm);
                    break :blk driver;
                }
                break :blk null;
            } else null;
            const vm_host = FieldVmHost{ .state = state, .draws = frame.s2_level_draws, .stage = stage_driver };
            var bag_buf: [64]s2_event_runtime.S2BagEntry = undefined;
            var bag_len: usize = 0;
            for (state.combat.progress.party.items()) |member| {
                for (member.inventory.slots) |slot_opt| {
                    const slot = slot_opt orelse continue;
                    if (bag_len < bag_buf.len) {
                        const qty_u8: u8 = @intCast(@min(@as(u16, 255), @max(@as(u16, 1), @as(u16, slot.uses))));
                        bag_buf[bag_len] = .{ .category = 0, .index = @backingInt(slot.id), .qty = qty_u8 };
                        bag_len += 1;
                    }
                }
            }
            var storage_buf: [64]s2_event_runtime.S2BagEntry = undefined;
            var storage_len: usize = 0;
            if (state.shared_item_catalogue) |catalogue| {
                const item_ledger = @import("item_ledger");
                for (state.shared_items) |entry_opt| {
                    const id = entry_opt orelse continue;
                    if (item_ledger.catalogue.findById(catalogue, id)) |item| {
                        if (storage_len < storage_buf.len) {
                            storage_buf[storage_len] = .{ .category = 0, .index = @truncate(item.source_item_id), .qty = 1 };
                            storage_len += 1;
                        }
                    }
                }
            }
            vm.tickWithHost(.{
                .actor_port = if (state.field_event == null) .{ .hero = &state.field_state, .package = state.package } else null,
                .hero_x = state.field_state.x,
                .hero_y = state.field_state.y,
                .hero_facing = state.field_state.facing,
                .direction = input.field.direction,
                .action = input.field.action,
                .cancel = input.field.cancel,
                .scene_ticks = state.field_state.scene_ticks,
                .party_slots = s2_event_runtime.activePartySlots(&state.combat),
                .potch = state.field_state.progress.money,
                .bag = bag_buf[0..bag_len],
                .storage = storage_buf[0..storage_len],
                .live_services = state.s2.live_battles,
            }, vm_host);
            if (stage_driver) |d| {
                try d.receive(vm);
                d.tickParty(vm, s2_event_runtime.activePartySlots(&state.combat));
            }
            if (vm.party_hold != null) return error.UnboundS2PartyOperation;
            if (vm.pending_party_change) |request| {
                const before = s2_event_runtime.activePartySlots(&state.combat) orelse return error.UnboundS2Formation;
                if (!std.mem.eql(u8, &request.before, &before) or vm.character_status == null) return error.UnboundS2Formation;
                const after = try s2_event_runtime.removalSlots(request);
                switch (request.operation) {
                    .leave => |cid| {
                        const id = s2_event_runtime.profileId(cid) orelse return error.UnboundS2Formation;
                        const plan = try roster.preparePartyLeave(state, id);
                        roster.commitPartyLeave(state, plan);
                    },
                    .dismiss_non_hero => {
                        const plan = try roster.preparePartyDismiss(state);
                        if (!std.mem.eql(u8, state.combat.progress.party.at(plan.keep).id, "hero")) return error.UnboundS2Formation;
                        roster.commitPartyDismiss(state, plan);
                    },
                    .compact => {},
                }
                std.debug.assert(std.mem.eql(u8, &after, &s2_event_runtime.activePartySlots(&state.combat).?));
                vm.finishPartyRemoval(before, after);
            }
            if (vm.takeWarp()) |warp| {
                if (state.package.roomIndex(warp.room_id)) |dest_idx| {
                    if (warp.same_overlay) if (state.s2.program_stage) |*driver| driver.sameOverlay(vm, warp.room_id);
                    state.field_state.enterRoom(dest_idx, .{ .x = warp.x, .y = warp.y });
                    if (warp.facing) |facing| state.field_state.facing = facing;
                    try exploration.onRoomChange(state, false);
                    return .none;
                }
            }
            if (vm.takeBgm()) |bgm_id| {
                state.s2.bgm_override = if (bgm_id == 0) null else bgm_id;
            }
            if (vm.takeLevelScale()) |scale| {
                s2_services.applyS2LevelScale(state, scale);
            }
            if (vm.takeMovie()) |movie_id| {
                state.active_movie = .{ .id = movie_id };
                return .none;
            }
            if (vm.takeService()) |svc| {
                return s2_services.handleS2Service(state, svc);
            }
            if (vm.pending_battle) |*request| {
                if (state.s2.live_battles) {
                    if (try s2_battle_bridge.begin(state, vm, request)) return .none;
                } else {
                    try s2_services.resolveS2Request(state, vm, request, frame);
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
