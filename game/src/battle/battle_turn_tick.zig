const std = @import("std");
const menu = @import("battle_menu");
const layout = @import("battle_layout.zig");
const presentation = @import("battle_presentation.zig");
const systems = @import("battle_rules");
const camera = @import("battle_camera");
const battle = @import("battle.zig");
const types_mod = @import("battle_types.zig");
const unite_host_mod = @import("battle_unite_host.zig");
const State = battle.State;
const Action = types_mod.Action;
const Input = types_mod.Input;
const UniteContext = unite_host_mod.UniteContext;
const uniteHost = unite_host_mod.uniteHost;
const departure = @import("battle_departure_data.zig");

pub fn hasDepartureFlights(self: *const State) bool {
    for (self.departures) |flight| if (flight != null) return true;
    return false;
}

fn retireDepartures(self: *State) void {
    for (&self.departures) |*slot| if (slot.*) |flight| {
        if (self.camera_ticks -% flight.started_at >= departure.offsets.len) slot.* = null;
    };
}

pub fn advanceDefeatDeparture(self: *State) void {
    if (self.phase != .defeat or !self.hasDepartureFlights()) return;
    self.camera_ticks +%= 1;
    retireDepartures(self);
}

pub fn startEncounter(self: *State) void {
    self.presentation_tick = 0;
    self.presentation = null;
    self.presentation_refusal = "";
    self.action_ticks = 0;
    self.dodge_idle_at = @splat(null);
    self.actor_sizes = @splat(4096);
    self.actor_world_offsets = @splat(.{ .x = 0, .y = 0, .z = 0 });
    self.actor_screen_offsets = @splat(.{ 0, 0 });
    self.camera_ticks = 0;
    self.formation_shifts = @splat(null);
    self.roc_cover = false;
    self.roc_attack_from_settled = false;
    self.hero_reaction_offset = false;
    self.front_hurt_at = @splat(null);
    self.front_hurt_repeated = @splat(false);
    self.roc_idle_at = null;
    self.roc_home_restored = false;
    self.round_start_pending = false;
    self.last_round_actor = 0;
    self.round_camera_choice = null;
    self.source_camera_hold = null;
    self.actor_camera = null;
    self.physical_numerator = 10;
    self.clearTemporaryStats();
    self.enemy_hp = .{ 0, 0, 0, 0, 0, 0 };
    for (0..self.enemyCount()) |index| self.enemy_hp[index] = self.enemy(index).max_hp;
    self.round = 1;
    self.asleep = @splat(0);
    self.status_icons = @splat(.{});
    self.unbalanced = @splat(0);
    self.active = null;
    self.coordinator = null;
    self.party_strikes = @splat(null);
    self.front_projectiles = @splat(null);
    self.medicine_action = null;
    self.revivals = @splat(null);
    self.knockout_pending = @splat(false);
    self.knockout_status = @splat(null);
    self.round_menu_pending = false;
    self.unite_boundaries = @splat(null);
    self.unite_returns = @splat(null);
    self.unite_reactions = @splat(null);
    self.selected_unites = @splat(null);
    self.unite_flags = @splat(0);
    self.unite_vm = .{};
    self.unite_scene = null;
    self.unite_trails = @splat(.{});
    self.trick_wave = null;
    self.martial_queue = null;
    self.actor_node_angles = @splat(@splat(0));
    self.last_targets = @splat(-1);
    self.pending_enemy_actor = null;
    self.pending_party_actor = null;
    self.enemy_branch_selection = null;
    self.enemy_magic_pulse = null;
    self.enemy_magic_damage = @splat(null);
    self.rewards_committed = false;
    self.reward_money = 0;
    self.reward_received = 0;
    self.loot_recipient = null;
    self.drop_received = false;
    self.dropped_item = null;
    self.loot_declined = false;
    self.award_exp = @splat(0);
    self.reward_levels = self.activeCharacters().levels;
    self.released_enemies = false;
    self.bribed_enemies = false;
    self.acted = @splat(false);
    self.actions = @splat(null);
    self.script.resetRun();
    self.enterRoundMenu();
    self.advanceStatusIcons();
}

/// Play the entrance when a field or world encounter takes over the screen.
pub fn beginEntrance(self: *State) void {
    if (self.phase == .defeat) return;
    self.phase = .entering;
    self.camera_ticks = 0;
    self.actor_camera = camera.ActorController.init(camera.entrance_view) catch return;
    self.actor_camera.?.requestBlock(camera.formation_view, battle.entrance.camera_updates) catch return;
}

pub fn canSelectItem(self: *const State, actor: usize, slot: usize) bool {
    const inventory = &self.progress.party.at(actor).inventory;
    if (slot >= inventory.count()) return false;
    const item = inventory.slots[slot].?;
    const rule = self.rules.consumable(item.id) orelse return false;
    return rule.uses == 0 or item.uses != 0;
}

fn firstBattleItem(self: *const State, actor: usize) ?usize {
    for (0..self.progress.party.at(actor).inventory.count()) |slot| {
        if (self.canSelectItem(actor, slot)) return slot;
    }
    return null;
}

fn firstSpellTarget(self: *const State, spell: systems.Spell) ?usize {
    if (spell.allies and self.spellValid(spell, self.actor)) return self.actor;
    const start = if (spell.allies) 0 else self.partyCount();
    const count = if (spell.allies) self.partyCount() else self.enemyCount();
    for (0..count) |index| {
        if (self.spellValid(spell, start + index)) return index;
    }
    return null;
}

pub fn canSelectSpell(self: *const State, index: usize) bool {
    if (!self.canCast(self.actor, index)) return false;
    const spell = self.content.systems.?.spells[index];
    return spell.group or firstSpellTarget(self, spell) != null;
}

pub const CommandMenu = struct {
    rows: [6]menu.Command = @splat(.attack),
    // Backing up can reopen a sleeping member for the rest of this command menu.
    reopened_sleepers: [6]bool = @splat(false),
    free_will: bool = false,
};

pub fn enterRoundMenu(self: *State) void {
    self.command_menu = .{};
    if (self.firstLiving(true) == null) {
        self.phase = .defeat;
        return;
    }
    openRoundMenu(self);
}

fn openRoundMenu(self: *State) void {
    advanceCommands(self, 0);
    if (self.content.systems != null) {
        self.phase = .battle_menu;
        self.selection = 0;
    }
}

fn canChooseCommand(self: *const State, member: usize) bool {
    return member < self.partyCount() and self.participates(member) and
        (self.actions[member] == null or self.actions[member].? != .assist);
}

fn advanceCommands(self: *State, first_position: usize) void {
    const order = self.formationOrder();
    for (order[first_position..]) |member| {
        if (!canChooseCommand(self, member)) continue;
        if (self.asleep[member] > 0 and !self.command_menu.reopened_sleepers[member]) continue;
        self.choose(member);
        return;
    }
    self.phase = .confirm_round;
    self.yes = true;
}

pub fn choose(self: *State, actor: usize) void {
    unite_host_mod.releaseUniteFor(self, actor);
    if (self.actions[actor]) |prior| if (prior == .unite) {
        if (self.unitePartner(actor)) |partner| self.actions[partner] = null;
    };
    self.actions[actor] = null;
    self.actor = actor;
    if (self.backend() == .s1_integrated and self.selected_unites[actor] != null and !self.canUniteIntegrated(actor)) self.selected_unites[actor] = null;
    self.picker = menu.Picker.init(.{ self.firstAttackTarget(actor) != null, true, self.canUseRune(actor), firstBattleItem(self, actor) != null, self.canUnite(actor) }, self.command_menu.rows[actor]) catch return;
    self.phase = .command;
    self.selection = 0;
}
pub fn queue(self: *State, action: Action) void {
    std.debug.assert(self.actor < self.partyCount() and self.participates(self.actor));
    if (action == .rune_attack and (!self.canPhysicalRune(self.actor) or action.rune_attack >= self.enemyCount() or self.enemy_hp[action.rune_attack] == 0)) return;
    if (action == .attack and !self.canAttackTarget(self.actor, action.attack)) return;
    if (action == .spell and !self.canCast(self.actor, action.spell.index)) return;
    if (action == .item) {
        const item = action.item;
        const inventory = self.progress.party.at(self.actor).inventory;
        if (item.target >= self.partyCount() or !self.participates(item.target) or !self.canSelectItem(self.actor, item.slot) or inventory.slots[item.slot].?.id != item.id) return;
    }
    if (action == .unite and self.backend() == .s1_integrated) {
        const planned = self.unitePlan(self.actor, action.unite) orelse return;
        var boundary = switch (planned) {
            .boundary => |value| value,
            .refusal => return,
        };
        var ctx = UniteContext{ .state = self, .boundary = &boundary, .leader = self.actor, .target_enemy = action.unite };
        boundary.commit(uniteHost(&ctx)) catch return;
        self.unite_boundaries[self.actor] = boundary;
        self.actions[self.actor] = action;
        self.last_targets[self.actor] = @intCast(self.partyCount() + 1 + action.unite);
    } else {
        if (action == .unite and !self.canUnite(self.actor)) return;
        self.actions[self.actor] = action;
        if (action == .unite) {
            const partner = self.unitePartner(self.actor) orelse unreachable;
            self.actions[partner] = .{ .assist = self.actor };
        }
        if (action == .attack) self.last_targets[self.actor] = @intCast(self.partyCount() + 1 + action.attack);
        if (action == .rune_attack) self.last_targets[self.actor] = @intCast(self.partyCount() + 1 + action.rune_attack);
    }
    self.command_menu.rows[self.actor] = switch (action) {
        .attack => .attack,
        .defend => .defend,
        .spell, .rune_attack => .rune,
        .item => .item,
        .unite, .assist => .unite,
    };
    advanceCommands(self, self.formationSlot(self.actor) + 1);
}

fn previousCommandActor(self: *const State, before_position: usize) ?usize {
    const order = self.formationOrder();
    var position = before_position;
    while (position > 0) {
        position -= 1;
        const member = order[position];
        if (canChooseCommand(self, member)) return member;
    }
    return null;
}

pub fn previousActor(self: *const State) ?usize {
    return previousCommandActor(self, self.formationSlot(self.actor));
}

fn backToCommand(self: *State, previous: ?usize) void {
    if (previous) |member| {
        if (self.asleep[member] > 0) self.command_menu.reopened_sleepers[member] = true;
        self.choose(member);
    } else if (self.content.systems != null) {
        self.actions = @splat(null);
        self.command_menu.rows = @splat(.attack);
        self.command_menu.free_will = false;
        openRoundMenu(self);
    } else {
        self.phase = .confirm_quit;
        self.yes = false;
    }
}
pub const TargetSelection = struct {
    first_actor: usize,
    count: usize,

    pub fn actorAt(self: TargetSelection, slot: usize) ?usize {
        return if (slot < self.count) self.first_actor + slot else null;
    }
};

pub fn targetSelection(self: *const State) ?TargetSelection {
    const party = switch (self.phase) {
        .target, .rune_target, .unite_target => false,
        .item_target => true,
        .spell_target => self.content.systems.?.spells[self.spell_slot].allies,
        else => return null,
    };
    return if (party) .{ .first_actor = 0, .count = self.partyCount() } else .{ .first_actor = self.partyCount(), .count = self.enemyCount() };
}

pub fn canSelectTarget(self: *const State, slot: usize) bool {
    const targets = self.targetSelection() orelse return false;
    const actor = targets.actorAt(slot) orelse return false;
    return switch (self.phase) {
        .target => self.canAttackTarget(self.actor, slot),
        .rune_target, .unite_target, .item_target => self.participates(actor),
        .spell_target => self.spellValid(self.content.systems.?.spells[self.spell_slot], actor),
        else => unreachable,
    };
}

pub fn selectedTargetActor(self: *const State) ?usize {
    return if (self.canSelectTarget(self.selection)) self.targetSelection().?.actorAt(self.selection) else null;
}

pub fn moveTarget(self: *State, backwards: bool) void {
    const targets = self.targetSelection() orelse return;
    const count = targets.count;
    for (0..count) |_| {
        self.selection = (self.selection + if (backwards) count - 1 else 1) % count;
        if (self.canSelectTarget(self.selection)) return;
    }
}

pub fn tick(self: *State, input: Input) void {
    if (self.script.rule_count > 0 and self.script.tick(self, input)) return;
    if (self.backend() == .s1_integrated and self.replay_draws == null and !input.restart) {
        var draws = systems.Draws{ .prng = self.random };
        self.tickReplay(input, &draws) catch |err| {
            self.presentation_refusal = @errorName(err);
            return;
        };
        self.random = draws.prng.?;
        self.script.enforceInvincibility(self);
        return;
    }
    self.tickCore(input);
    self.script.enforceInvincibility(self);
}

fn beginCommandRound(self: *State) void {
    self.round_start_pending = self.content.round_start != null and self.sourceRounds();
    if (!self.round_start_pending) @import("battle_turn").resetRoundTurns(self);
    self.active = null;
    self.phase = .resolving;
}

fn tickBattleMenu(self: *State, input: Input) void {
    if (input.up) self.selection = (self.selection + 3) % 4;
    if (input.down) self.selection = (self.selection + 1) % 4;
    if (input.cancel) {
        self.phase = .confirm_quit;
        self.yes = false;
    } else if (input.confirm) switch (self.selection) {
        0 => advanceCommands(self, 0),
        1 => {
            self.actions = @splat(.defend);
            self.released_enemies = self.canLetGo();
            if (self.released_enemies) {
                self.phase = .escaped;
            } else if (self.canEscape()) {
                self.acted = @splat(false);
                self.phase = .resolving;
                self.action_ticks = 0;
                const first = self.firstLiving(true).?;
                self.active = .{ .actor = first, .target = first, .kind = .escape };
            } else self.phase = .run_refused;
        },
        2 => if (self.content.encounters[self.encounter].bribe_cost) |cost| {
            self.actions = @splat(.defend);
            if (self.canEscape() and self.progress.money >= cost) {
                self.progress.money -= cost;
                self.bribed_enemies = true;
                self.phase = .escaped;
            } else self.phase = .bribe_refused;
        },
        3 => if (self.canFreeWill()) {
            self.chooseFreeWill();
            self.command_menu.free_will = true;
            self.phase = .confirm_round;
            self.yes = true;
        },
        else => unreachable,
    };
}

fn tickCommandPicker(self: *State, input: Input) void {
    switch (self.picker.update(.{ .up = input.up, .down = input.down, .confirm = input.confirm, .cancel = input.cancel })) {
        .none => {},
        .cancelled => backToCommand(self, self.previousActor()),
        .confirmed => |command| {
            self.command_menu.rows[self.actor] = command;
            switch (command) {
                .attack => {
                    self.selection = self.firstAttackTarget(self.actor).?;
                    self.phase = .target;
                },
                .defend => self.queue(.defend),
                .item => {
                    self.selection = firstBattleItem(self, self.actor) orelse return;
                    self.phase = .item;
                },
                .rune => {
                    if (self.canPhysicalRune(self.actor)) {
                        self.selection = self.firstLiving(false).? - self.partyCount();
                        self.phase = .rune_target;
                        return;
                    }
                    const smenu = self.spellMenu(self.actor);
                    if (smenu.len == 0) return;
                    self.selection = 0;
                    for (smenu.slice(), 0..) |entry, idx| if (entry.spell) |spell| if (self.canSelectSpell(spell)) {
                        self.selection = idx;
                        break;
                    };
                    self.phase = .spell;
                },
                .unite => {
                    self.selection = self.firstLiving(false).? - self.partyCount();
                    self.phase = .unite_target;
                },
            }
        },
    }
}

fn tickTargetSelection(self: *State, input: Input) void {
    const party = self.phase == .item_target;
    if (input.cancel) {
        self.phase = if (party) .item else .command;
        if (party) self.selection = self.item_slot;
        return;
    }
    const unite_choice = self.phase == .unite_target and self.backend() == .s1_integrated;
    if (unite_choice and (input.left or input.right)) self.cycleUnite(self.actor, input.left);
    if (input.up or (!unite_choice and input.left)) self.moveTarget(true);
    if (input.down or (!unite_choice and input.right)) self.moveTarget(false);
    if (input.confirm) {
        if (party) {
            self.queue(.{ .item = .{ .slot = self.item_slot, .target = self.selection, .id = self.progress.party.at(self.actor).inventory.slots[self.item_slot].?.id } });
        } else if (self.phase == .unite_target) self.queue(.{ .unite = self.selection }) else if (self.phase == .rune_target) self.queue(.{ .rune_attack = self.selection }) else self.queue(.{ .attack = self.selection });
    }
}

fn tickItemMenu(self: *State, input: Input) void {
    if (input.cancel) {
        self.phase = .command;
        return;
    }
    const count = self.progress.party.at(self.actor).inventory.count();
    const first = firstBattleItem(self, self.actor) orelse {
        self.phase = .command;
        return;
    };
    if (!self.canSelectItem(self.actor, self.selection)) self.selection = first;
    if (input.up != input.down) {
        const step = if (input.up) count - 1 else 1;
        for (0..count) |_| {
            self.selection = (self.selection + step) % count;
            if (self.canSelectItem(self.actor, self.selection)) break;
        }
    }
    if (input.confirm) {
        const id = self.progress.party.at(self.actor).inventory.slots[self.selection].?.id;
        const definition = self.rules.consumable(id) orelse return;
        self.item_slot = self.selection;
        if (definition.partyWide()) {
            self.queue(.{ .item = .{ .slot = self.item_slot, .target = self.actor, .id = id } });
        } else {
            self.selection = self.actor;
            self.phase = .item_target;
        }
    }
}

fn tickSpellMenu(self: *State, input: Input) void {
    if (input.cancel) {
        self.phase = .command;
        return;
    }
    const smenu = self.spellMenu(self.actor);
    if (smenu.len == 0) {
        self.phase = .command;
        return;
    }
    if (self.selection >= smenu.len) self.selection = 0;
    if (input.up) self.selection = (self.selection + smenu.len - 1) % smenu.len;
    if (input.down) self.selection = (self.selection + 1) % smenu.len;
    if (input.confirm) {
        self.spell_slot = smenu.items[self.selection].spell orelse return;
        const spell = self.content.systems.?.spells[self.spell_slot];
        if (!self.canCast(self.actor, self.spell_slot)) return;
        if (spell.group) self.queue(.{ .spell = .{ .index = self.spell_slot, .target = 0 } }) else {
            self.selection = firstSpellTarget(self, spell) orelse return;
            self.phase = .spell_target;
        }
    }
}

fn tickSpellTarget(self: *State, input: Input) void {
    const spell = self.content.systems.?.spells[self.spell_slot];
    const selected = if (self.canSelectTarget(self.selection)) self.selection else firstSpellTarget(self, spell);
    if (input.cancel or selected == null) {
        self.phase = .spell;
        const smenu = self.spellMenu(self.actor);
        self.selection = smenu.findSpell(self.spell_slot) orelse 0;
        return;
    }
    if (self.selection != selected.?) {
        self.selection = selected.?;
        return;
    }
    const back = input.up or input.left;
    const forward = input.down or input.right;
    if (back != forward) self.moveTarget(back);
    if (input.confirm) self.queue(.{ .spell = .{ .index = self.spell_slot, .target = self.selection } });
}

fn tickLootPhase(self: *State, input: Input) void {
    switch (self.phase) {
        .loot => {
            if (input.up or input.left) self.selection = (self.selection + self.partyCount() - 1) % self.partyCount();
            if (input.down or input.right) self.selection = (self.selection + 1) % self.partyCount();
            if (input.cancel) {
                self.phase = .confirm_leave_loot;
                self.yes = false;
            }
            if (input.confirm) {
                const inventory = &self.progress.party.at(self.selection).inventory;
                if (inventory.count() < 9) {
                    inventory.slots[inventory.count()] = self.dropped_item.?;
                    self.drop_received = true;
                    self.loot_recipient = self.selection;
                    self.phase = .victory;
                } else {
                    self.actor = self.selection;
                    self.selection = 0;
                    self.phase = .loot_replace;
                }
            }
        },
        .loot_replace => {
            if (input.up) self.selection = (self.selection + 8) % 9;
            if (input.down) self.selection = (self.selection + 1) % 9;
            if (input.cancel) {
                self.phase = .loot;
                self.selection = self.actor;
            }
            if (input.confirm and !self.itemEquipped(self.actor, self.selection)) {
                self.item_slot = self.selection;
                self.yes = false;
                self.phase = .confirm_loot_replace;
            }
        },
        .confirm_loot_replace, .confirm_leave_loot => {
            const leaving = self.phase == .confirm_leave_loot;
            if (input.up or input.down or input.left or input.right) self.yes = !self.yes;
            if (input.cancel or (input.confirm and !self.yes)) self.phase = if (leaving) .loot else .loot_replace else if (input.confirm) {
                if (leaving) self.loot_declined = true else {
                    self.progress.party.at(self.actor).inventory.slots[self.item_slot] = self.dropped_item.?;
                    self.drop_received = true;
                    self.loot_recipient = self.actor;
                }
                self.phase = .victory;
            }
        },
        else => unreachable,
    }
}

pub fn tickCore(self: *State, input: Input) void {
    defer self.advanceStatusIcons();
    defer self.advanceEnemyIdle();
    self.unite_vm.beginSoundFrame(self.camera_ticks +% 1);
    for (0..self.partyCount() + self.enemyCount()) |member| if (self.unite_vm.ownsActor(member)) {
        self.unite_vm.previous_points[member] = layout.actorLayoutPtr(self, member).point;
    };
    for (self.unite_vm.auxiliary, 0..) |maybe, index| if (maybe) |actor| {
        self.unite_vm.previous_points[self.unite_vm.actors.len + index] = layout.auxiliaryPointPtr(self, actor);
    };
    var trail_previous: [6]presentation.ScreenPoint = @splat(.{ .x = 0, .y = 0, .depth = 1 });
    if (self.active != null and self.active.?.kind == .unite) for (0..self.partyCount()) |member| {
        if (self.uniteTrack(member)) |track| if (track.trail != null) {
            trail_previous[member] = layout.actorLayoutPtr(self, member).point;
        };
    };
    defer self.advanceUniteTrails(trail_previous);
    if (self.phase == .defeat and (self.content.world_art != null or self.hasDepartureFlights())) {
        self.advanceDefeatDeparture();
        return;
    }
    if (self.content.world_art != null) self.presentation_tick +%= 1;
    self.camera_ticks +%= 1;
    retireDepartures(self);
    const advance_unite_tail = self.phase != .resolving;
    defer if (advance_unite_tail) {
        const has_actors = self.unite_vm.hasActors();
        if (has_actors) self.advancePhysicalRunes();
        self.advanceActorCamera();
        if (has_actors) self.advanceUniteActors() else self.advanceUniteReactionEvents();
    };
    if (input.restart and (self.phase == .complete or self.phase == .defeat)) {
        self.restart();
        return;
    }
    switch (self.phase) {
        .entering => {
            if (self.camera_ticks == battle.entrance.cursor_at) {
                self.actor_camera = null;
                self.enterRoundMenu();
            }
        },
        .intro => {
            if (input.confirm) self.enterRoundMenu();
            if (input.cancel) {
                self.phase = .confirm_quit;
                self.yes = false;
            }
        },
        .battle_menu => tickBattleMenu(self, input),
        .command => tickCommandPicker(self, input),
        .target, .item_target, .unite_target, .rune_target => tickTargetSelection(self, input),
        .item => tickItemMenu(self, input),
        .spell => tickSpellMenu(self, input),
        .spell_target => tickSpellTarget(self, input),
        .escaped => {
            if (input.confirm) self.phase = .complete;
        },
        .run_refused, .bribe_refused => if (input.confirm) beginCommandRound(self),
        .confirm_round => {
            if (input.confirm and self.yes) {
                beginCommandRound(self);
            } else if (input.cancel or input.confirm) {
                backToCommand(self, if (self.command_menu.free_will) null else previousCommandActor(self, battle.Party.capacity));
            } else if (input.left or input.right or input.up or input.down) self.yes = !self.yes;
        },
        .resolving => self.resolveTick(),
        .loot, .loot_replace, .confirm_loot_replace, .confirm_leave_loot => tickLootPhase(self, input),
        .victory => if (input.confirm) {
            if (!self.rewardReady()) {
                self.phase = .loot;
                self.selection = 0;
                return;
            }
            if (self.encounter + 1 < self.content.encounters.len) {
                self.encounter += 1;
                self.startEncounter();
            } else self.phase = .complete;
        },
        .complete, .defeat => {
            if (input.cancel) self.quit_requested = true;
            if (input.confirm) self.restart();
        },
        .confirm_quit => {
            if (input.left or input.right or input.up or input.down) self.yes = !self.yes;
            if (input.cancel) self.enterRoundMenu() else if (input.confirm) {
                if (self.yes) self.quit_requested = true else self.enterRoundMenu();
            }
        },
    }
}
