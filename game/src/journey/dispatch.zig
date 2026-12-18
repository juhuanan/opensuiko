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
    if (state.s2_naming != null) return .s2_naming;
    if (state.teleport_session != null or state.s2_teleport != null) return .teleport;
    if (state.side_game != null) return .side_game;
    if (state.s2_minigame != null) return .s2_minigame;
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
    if (!ordinary) if (state.s2_vm) |*vm| {
        vm.expirePartyArgs();
        // Other engines (including a field menu or party selection) do not
        // supply independent observations of the two native guest slots.
        vm.invalidatePartyOrigin();
        if (state.s2_growth) |*session| session.invalidate();
    };
    if (state.mode != .field) {
        if (state.s2_program_stage) |*driver| driver.revoke();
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
            if (state.s2_naming) |*prompt| {
                if (input.erase) prompt.backspace();
                if (input.text.len > 0) prompt.appendText(input.text);
                if (input.field.cancel) {
                    state.s2_naming = null;
                } else if (input.field.action) {
                    const name = prompt.slice();
                    if (name.len > 0) {
                        if (state.s2_vm) |*vm| switch (prompt.kind) {
                            .castle => vm.setCastleName(name),
                            .army => vm.setArmyName(name),
                            .hero_alias => vm.setUndercoverAliases(name, vm.nanamiAlias()),
                            .nanami_alias => vm.setUndercoverAliases(vm.heroAlias(), name),
                        };
                        state.s2_naming = null;
                    }
                }
            }
            state.elapsed_ticks +|= 1;
            return .{};
        },
        .teleport => {
            if (state.s2_teleport) |*menu| {
                if (input.field.cancel) {
                    state.s2_teleport = null;
                } else if (input.field.menu_direction == .up) {
                    menu.moveUp();
                } else if (input.field.menu_direction == .down) {
                    menu.moveDown();
                } else if (input.field.action) {
                    const dest = menu.selected();
                    if (state.package.roomIndex(dest.room_id)) |dest_idx| {
                        const spawn = resolveS2TeleportSpawn(state, dest.room_id, state.package.rooms[dest_idx]);
                        state.field_state.enterRoom(dest_idx, spawn);
                        state.s2_teleport = null;
                        try exploration.onRoomChange(state, false);
                    } else {
                        state.s2_teleport = null;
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
            if (state.s2_minigame) |*session| {
                const done = session.tick(.{
                    .direction = input.field.menu_direction orelse input.field.direction,
                    .confirm = input.field.action,
                    .cancel = input.field.cancel,
                });
                if (done) |res| {
                    if (res.potch_reward > 0) {
                        state.field_state.progress.money = @min(@as(u32, 999_999), state.field_state.progress.money +| res.potch_reward);
                    }
                    if (state.s2_vm) |*vm| {
                        vm.last_choice = if (res.won) 0 else 1;
                    }
                    state.s2_minigame = null;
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
                    if (state.s2_vm) |*vm| {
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
            const visit = if (state.mode == .field and state.menu.phase == .closed and state.field_state.dialogue == null and state.s2_vm != null) state.s2_vm.?.room_visit else null;
            const effect = try tickWorldOrEvent(state, frame);
            // Same visit only, after the real event and shared movement owners.
            if (visit) |v| if (state.mode == .field and state.menu.phase == .closed and state.field_state.dialogue == null) {
                if (state.s2_vm) |*vm| {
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

const FieldLevelHost = struct {
    state: *journey.State,
    draws: ?*battle.systems.Draws,
    fn apply(raw: *anyopaque, vm: *const s2_event_runtime.State, site: *const s2_event_runtime.program.levels.Site) anyerror!?s2_event_runtime.program.Bank {
        const h: *@This() = @ptrCast(@alignCast(raw));
        if (h.state.s2_vm == null or vm != &h.state.s2_vm.?) return error.UnboundS2LevelCustody;
        const session = if (h.state.s2_growth) |*s| s else return error.UnboundS2LevelCustody;
        return session.apply(h.state, vm, site, h.draws);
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
        if (state.s2_vm) |*vm| {
            const stage = if (state.s2_program_stage) |*driver| if (vm.current_room != null) try driver.port(&state.package, vm) else null else null;
            var levels = FieldLevelHost{ .state = state, .draws = frame.s2_level_draws };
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
            vm.tick(.{
                .levels = .{ .owner = &levels, .apply = FieldLevelHost.apply },
                .stage = stage,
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
                .live_services = state.s2_live_battles,
            });
            if (stage != null) {
                const d = &state.s2_program_stage.?;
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
                    if (warp.same_overlay) if (state.s2_program_stage) |*driver| driver.sameOverlay(vm, warp.room_id);
                    state.field_state.enterRoom(dest_idx, .{ .x = warp.x, .y = warp.y });
                    if (warp.facing) |facing| state.field_state.facing = facing;
                    try exploration.onRoomChange(state, false);
                    return .none;
                }
            }
            if (vm.takeBgm()) |bgm_id| {
                state.s2_bgm_override = if (bgm_id == 0) null else bgm_id;
            }
            if (vm.takeLevelScale()) |scale| {
                applyS2LevelScale(state, scale);
            }
            if (vm.takeMovie()) |movie_id| {
                state.active_movie = .{ .id = movie_id };
                return .none;
            }
            if (vm.takeService()) |svc| {
                return handleS2Service(state, svc);
            }
            if (vm.pending_battle) |*request| {
                if (state.s2_live_battles) {
                    if (try s2_battle_bridge.begin(state, vm, request)) return .none;
                } else {
                    try resolveS2Request(state, vm, request, frame);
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

fn findS2MerchantResource(state: *const journey.State, svc: s2_event_runtime.ServiceRequest) ?*const journey.s2_merchants.Resource {
    const packet = state.s2_merchants orelse return null;
    for (packet.areas) |*a| {
        if (a.region == svc.region and a.area == svc.area) {
            if (a.find(svc.scene, svc.event, svc.pc)) |site| return a.record(site);
        }
    }
    return null;
}

fn applyS2LevelScale(state: *journey.State, scale: s2_event_runtime.PendingLevelScale) void {
    const ref_id = s2_event_runtime.profileId(scale.ref_cid) orelse return;
    const target_id = s2_event_runtime.profileId(scale.target_cid) orelse return;
    var ref_lvl: ?u8 = null;
    for (0..state.combat.partyCount()) |i| {
        if (std.mem.eql(u8, state.combat.progress.party.at(i).id, ref_id)) {
            ref_lvl = state.combat.characterAt(i).level;
            break;
        }
    }
    if (ref_lvl == null) {
        for (state.roster.reserves) |maybe_slot| {
            const slot = maybe_slot orelse break;
            if (std.mem.eql(u8, state.combat.progress.party.backing()[slot].id, ref_id)) {
                ref_lvl = state.combat.characters[slot].level;
                break;
            }
        }
    }
    const base = ref_lvl orelse return;
    const desired: u8 = if (scale.subtract)
        @max(@as(u8, 1), base -| scale.delta)
    else
        @min(@as(u8, 99), base +| scale.delta);
    var changed = false;
    for (0..state.combat.partyCount()) |i| {
        const m = state.combat.progress.party.at(i);
        const ch = state.combat.characterMut(i);
        if (std.mem.eql(u8, m.id, target_id) and ch.level < desired) {
            const diff: u16 = desired - ch.level;
            ch.level = desired;
            m.max_hp +|= diff * 12;
            m.hp = m.max_hp;
            changed = true;
            break;
        }
    }
    if (!changed) {
        for (state.roster.reserves) |maybe_slot| {
            const slot = maybe_slot orelse break;
            const m = &state.combat.progress.party.backing()[slot];
            const ch = &state.combat.characters[slot];
            if (std.mem.eql(u8, m.id, target_id) and ch.level < desired) {
                const diff: u16 = desired - ch.level;
                ch.level = desired;
                m.max_hp +|= diff * 12;
                m.hp = m.max_hp;
                changed = true;
                break;
            }
        }
    }
    if (changed) state.syncProgressToField();
}

fn handleS2Service(state: *journey.State, svc: s2_event_runtime.ServiceRequest) pause.Effect {
    const resource = findS2MerchantResource(state, svc);
    switch (svc.kind) {
        .inn => {
            const rate: u16 = if (resource) |r| r.potch_per_member orelse svc.price_per_member else svc.price_per_member;
            const cost: u32 = @as(u32, rate) * @as(u32, @intCast(state.field_state.progress.party.len));
            if (cost > 0 and state.field_state.progress.money < cost) {
                state.menu.notify("Not enough potch.");
                return .none;
            }
            state.field_state.progress.money -= cost;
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
        .item_shop, .armor_shop, .hq_shop, .trading_post, .blacksmith, .rune_master, .appraisal, .warehouse, .save_point, .bathhouse, .library, .window_styles, .sound_themes, .music_player => {
            const use_s2_rune_shop = svc.kind == .rune_master and state.s2_item_catalogue != null;
            const facility: field.game_state.event_runtime.FieldService = switch (svc.kind) {
                .item_shop, .armor_shop, .hq_shop, .trading_post => .shop,
                .blacksmith => .blacksmith,
                .rune_master => if (use_s2_rune_shop) .shop else .rune_master,
                .appraisal => .appraisal,
                .warehouse => .storage,
                .save_point => .save_point,
                .bathhouse => .bathhouse,
                .library => .library,
                .window_styles => .window_styles,
                .sound_themes => .sound_themes,
                .music_player => .music_player,
                else => unreachable,
            };
            state.menu.s2_shop_len = 0;
            state.menu.s2_trading_post = svc.kind == .trading_post;
            state.menu.s2_trade_region = svc.region;
            state.menu.s2_trade_area = svc.area;
            state.menu.s2_shop_title = switch (svc.kind) {
                .armor_shop => "Armor Shop",
                .hq_shop => "HQ Item & Armor Shop",
                .trading_post => "Trading Post",
                .rune_master => if (svc.id == 35) "HQ Rune Shop" else "Rune Shop",
                else => "Item Shop",
            };
            if (svc.kind == .item_shop or svc.kind == .armor_shop or svc.kind == .hq_shop or svc.kind == .trading_post or use_s2_rune_shop) {
                if (state.s2_item_catalogue) |cat| {
                    if (svc.kind == .trading_post) {
                        const rows = cat.banks[4].rows;
                        var priced_count: usize = 0;
                        for (rows) |row| {
                            if (row.label == .named and row.base_potch > 0) priced_count += 1;
                        }
                        if (priced_count > 0) {
                            const start = (@as(usize, svc.region) * 5 + svc.area) % priced_count;
                            var seen: usize = 0;
                            for (0..2) |_| {
                                for (rows) |row| {
                                    if (row.label != .named or row.base_potch == 0) continue;
                                    if (seen >= start and state.menu.s2_shop_len < 10 and state.menu.s2_shop_len < state.menu.s2_shop_buf.len) {
                                        state.menu.s2_shop_buf[state.menu.s2_shop_len] = .{
                                            .category = 4,
                                            .index = row.index,
                                            .name = row.name.?,
                                            .price = pause.State.s2TradePrice(row.base_potch, svc.region, svc.area, row.index),
                                        };
                                        state.menu.s2_shop_len += 1;
                                    }
                                    seen += 1;
                                }
                            }
                        }
                    } else if (svc.kind == .hq_shop) {
                        for ([2]u8{ 0, 1 }) |cat_idx| {
                            var added: usize = 0;
                            for (cat.banks[cat_idx].rows) |row| {
                                if (row.label != .named or row.base_potch == 0) continue;
                                if (added >= 6 or state.menu.s2_shop_len >= state.menu.s2_shop_buf.len) break;
                                state.menu.s2_shop_buf[state.menu.s2_shop_len] = .{
                                    .category = cat_idx,
                                    .index = row.index,
                                    .name = row.name.?,
                                    .price = row.base_potch,
                                };
                                state.menu.s2_shop_len += 1;
                                added += 1;
                            }
                        }
                    } else {
                        if (resource) |r| if (r.shelf) |shelf| {
                            for (shelf.primary) |key| {
                                if (state.menu.s2_shop_len >= state.menu.s2_shop_buf.len) break;
                                if (cat.named(key.category, key.index)) |row| {
                                    state.menu.s2_shop_buf[state.menu.s2_shop_len] = .{
                                        .category = key.category,
                                        .index = key.index,
                                        .name = row.name.?,
                                        .price = row.base_potch,
                                    };
                                    state.menu.s2_shop_len += 1;
                                }
                            }
                        };
                        if (state.menu.s2_shop_len == 0) {
                            const cat_idx: u8 = switch (svc.kind) {
                                .armor_shop => 1,
                                .rune_master => 2,
                                else => 0,
                            };
                            for (cat.banks[cat_idx].rows) |row| {
                                if (row.label != .named or row.base_potch == 0) continue;
                                if (state.menu.s2_shop_len >= 6 or state.menu.s2_shop_len >= state.menu.s2_shop_buf.len) break;
                                state.menu.s2_shop_buf[state.menu.s2_shop_len] = .{
                                    .category = cat_idx,
                                    .index = row.index,
                                    .name = row.name.?,
                                    .price = row.base_potch,
                                };
                                state.menu.s2_shop_len += 1;
                            }
                        }
                    }
                }
                state.menu.stock_slot = 0;
            }
            const service_id: u8 = if (svc.kind == .blacksmith)
                if (svc.id == 37) @as(u8, 16) else if (resource) |r| @max(@as(u8, 1), @min(@as(u8, 16), r.index +| 5)) else @as(u8, 16)
            else
                @truncate(svc.id);
            state.field_state.pending_service = .{ .kind = facility, .id = service_id };
            const effect = state.menu.tickWithArrival(state.package, &state.field_state, .{}, .immediate);
            state.syncProgressFromField();
            return effect;
        },
        .tablet => {
            var flags: [108]u8 = @splat(0);
            if (state.s2_vm) |*vm| {
                flags = vm.tabletFlags();
            } else if (state.field_state.progress.story.scenario) |story| {
                flags = story.recruit_flags;
            }
            flags[8] |= 1;
            state.menu.tablet_view = pause.tablet.loadView(flags);
            state.menu.field_facility = .tablet;
            state.menu.phase = .tablet;
            return .none;
        },
        .party_change => {
            state.menu.phase = .formation;
            state.menu.member = 0;
            state.menu.slot = 0;
            return .none;
        },
        .teleport => {
            if (journey.S2TeleportMenu.open(state.package)) |menu| {
                state.s2_teleport = menu;
            } else {
                state.menu.notify("Viki has nowhere to teleport right now.");
            }
            return .none;
        },
        .ending => {
            modes.startEnding(state, std.heap.page_allocator) catch {
                state.menu.notify("The ending sequence is unavailable.");
            };
            return .none;
        },
        .dice => {
            state.menu.notify("Tai Ho's Chinchirorin: roll 4-5-6 to win triple potch.");
            return .none;
        },
        .cook_off, .dance, .fishing, .whack_a_mole, .rope_climb => {
            const kind: journey.s2_minigames.Kind = switch (svc.kind) {
                .cook_off => .cook_off,
                .dance => .dance,
                .fishing => .fishing,
                .whack_a_mole => .whack_a_mole,
                .rope_climb => .rope_climb,
                else => unreachable,
            };
            const seed: u32 = @max(@as(u32, 1), @as(u32, @truncate(state.elapsed_ticks +% 1)) ^ @as(u32, svc.id));
            state.s2_minigame = journey.s2_minigames.Session.init(kind, @truncate(svc.id), seed);
            return .none;
        },
    }
}

fn resolveS2TeleportSpawn(state: *const journey.State, room_id: []const u8, room: field.Room) field.Point {
    if (state.s2_vm) |vm| {
        if (vm.packet.findRoom(room_id)) |ev_room| {
            for (vm.packet.areas) |area| {
                if (area.region == ev_room.region and area.area == ev_room.area) {
                    const wanted: field.Point = .{ .x = @as(i32, area.default_x) * 8, .y = @as(i32, area.default_y) * 8 };
                    if (room.contains(wanted.x, wanted.y) and room.canStand(wanted.x, wanted.y)) return wanted;
                    break;
                }
            }
        }
    }
    const cx: i32 = @divTrunc(room.width, 2);
    const cy: i32 = @divTrunc(room.height, 2);
    var radius: i32 = 0;
    while (radius < 32) : (radius += 1) {
        var dy: i32 = -radius;
        while (dy <= radius) : (dy += 1) {
            var dx: i32 = -radius;
            while (dx <= radius) : (dx += 1) {
                const px = cx + dx * 8;
                const py = cy + dy * 8;
                if (room.contains(px, py) and room.canStand(px, py)) return .{ .x = px, .y = py };
            }
        }
    }
    var py: i32 = 0;
    while (py < room.height) : (py += 8) {
        var px: i32 = 0;
        while (px < room.width) : (px += 8) {
            if (room.canStand(px, py)) return .{ .x = px, .y = py };
        }
    }
    return .{ .x = 0, .y = 0 };
}

/// A compiled S2 formation is not a runnable shared battle. Keep its field
/// fiber and save blocked until a future owner really enters and completes it.
/// Never apply a global trial's ordinal, ID-only name, or S1 random here.
fn resolveS2Request(state: *journey.State, vm: *const s2_event_runtime.State, request: *s2_event_runtime.PendingBattle, frame: SimulationInput) !void {
    const site = request.site;
    if (frame.s2_formation_draw) |diagnostic| {
        if (diagnostic.vm != vm or !std.meta.eql(site, diagnostic.site)) return error.StaleS2BattleDraw;
    }
    if (request.result == .held_ordinal or request.result == .selected_source) return;
    const before = std.meta.activeTag(request.result);
    defer if (before != std.meta.activeTag(request.result))
        std.log.warn("S2 field {d}/{d}/{d} event {d} PC {d}: selector {d} held ({s})", .{ site.region, site.area, site.scene, site.event, site.pc, site.selector, @tagName(request.result) });
    if (!site.ordinary()) {
        request.result = .other_route;
        return;
    }
    const source = state.combat.content.s2_ordinary_formations orelse {
        request.result = .missing_catalog;
        return;
    };
    const bound = source.findDiagnostic(site.region, site.area, site.selector) orelse {
        request.result = .unknown_selector;
        return;
    };
    const diagnostic = frame.s2_formation_draw orelse {
        request.result = if (bound.encounter.ordinals != null) .incomplete_selector else .{ .needs_native_draw = bound.encounter.source_offset };
        return;
    };
    const stream = diagnostic.cursor;
    if (!stream.valid() or stream.bios_state == null) return error.UnboundS2NativeRandom;
    var proposed = try state.s2_random.diagnostic(vm, vm.room_visit, stream);
    const ordinal = try bound.encounter.ordinalForDraw(try proposed.next());
    const pick: s2_event_runtime.PendingBattle.Pick = .{ .descriptor = bound.encounter.source_offset, .ordinal = ordinal, .formation = null };
    const result: @TypeOf(request.result) = if (bound.encounter.at(ordinal)) |v| blk: {
        var chosen = pick;
        chosen.formation = v.source_offset;
        break :blk .{ .selected_source = chosen };
    } else |err| switch (err) {
        error.UnboundS2SelectedVariant => blk: {
            var held = pick;
            held.formation = bound.encounter.ordinals.?[ordinal - 1].held.source_offset;
            break :blk .{ .held_ordinal = held };
        },
        else => return err,
    };
    // Publish the draw exactly once, including an originally weighted hold.
    try state.s2_random.commit(vm, vm.room_visit, &proposed);
    request.result = result;
}
