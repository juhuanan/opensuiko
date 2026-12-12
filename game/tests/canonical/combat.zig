const std = @import("std");
const field = @import("field");
const battle = @import("battle");
const journey = @import("journey");
const pause_menu = @import("pause_menu");
const canonical_field_input = @import("field_input.zig");
const drainFieldEvent = canonical_field_input.drainFieldEvent;

fn needsFieldMedicine(member: battle.Member, medicine_id: field.items.Id) bool {
    const threshold: u32 = if (medicine_id == .mega_medicine) 3 else 2;
    return member.hp != 0 and @as(u32, member.hp) * 4 < @as(u32, member.max_hp) * threshold;
}

pub fn prepareWithCarriedMedicine(state: *journey.State, medicine_id: field.items.Id) !void {
    for (0..12) |_| {
        if (state.field_event != null) return;
        const wounded = for (state.combat.progress.party.items()) |member| {
            if (needsFieldMedicine(member.*, medicine_id)) break true;
        } else false;
        if (!wounded) break;
        const owner = for (state.combat.progress.party.items(), 0..) |member, index| {
            const has_medicine = for (member.inventory.slots) |item| {
                if (item != null and item.?.id == medicine_id) break true;
            } else false;
            if (has_medicine) break index;
        } else break;
        restoreWithOwnedMedicine(state, owner, medicine_id, true, null) catch |err| switch (err) {
            error.FieldEventOwnsInput => return,
            else => return err,
        };
    }
}

pub fn finishBattleWith(state: *journey.State, phase: battle.Phase) !void {
    state.combat.phase = phase;
    var ticks: usize = 0;
    while (state.mode == .battle or state.mode == .defeat) : (ticks += 1) {
        if (ticks >= 256) return error.BattleFinishTimeout;
        if (state.mode == .battle and phase == .defeat) {
            _ = try state.tickWithFieldEvents(.{}, .{});
            continue;
        }
        if (state.mode == .defeat and state.combat.hasDepartureFlights()) {
            _ = try state.tickWithFieldEvents(.{}, .{});
            continue;
        }
        _ = try state.tickWithFieldEvents(.{}, .{ .confirm = true });
        if (state.field_event != null and state.mode == .field) break;
    }
}

pub fn restoreWithMedicine(state: *journey.State, owner: usize, critical_only: bool) !void {
    return restoreWithOwnedMedicine(state, owner, .medicine, critical_only, null);
}

pub fn restoreWithOwnedMedicine(state: *journey.State, owner: usize, medicine_id: field.items.Id, critical_only: bool, only_target: ?usize) !void {
    const slot = for (state.combat.progress.party.at(owner).inventory.slots, 0..) |item, index| {
        if (item != null and item.?.id == medicine_id) break index;
    } else return error.MissingMedicine;
    const confirm: pause_menu.Input = .{ .field = .{ .action = true } };
    _ = try state.tickWithFieldEvents(.{ .menu = true }, .{});
    if (state.menu.phase == .closed and state.field_event != null) return error.FieldEventOwnsInput;
    try std.testing.expectEqual(.root, state.menu.phase);
    while (state.menu.selected != .item) _ = try state.tickWithFieldEvents(.{ .field = .{ .menu_direction = .up } }, .{});
    _ = try state.tickWithFieldEvents(confirm, .{});
    while (state.menu.member != owner) _ = try state.tickWithFieldEvents(.{ .right = true }, .{});
    for (0..slot) |_| _ = try state.tickWithFieldEvents(.{ .field = .{ .menu_direction = .down } }, .{});
    for (state.combat.progress.party.items(), 0..) |member, target| {
        if (only_target != null and only_target.? != target) continue;
        if (member.hp == 0 or (critical_only and !needsFieldMedicine(member.*, medicine_id))) continue;
        while (member.hp < member.max_hp) {
            const medicine = state.combat.progress.party.at(owner).inventory.slots[slot] orelse {
                if (critical_only) break;
                return error.MissingMedicine;
            };
            if (medicine.id != medicine_id) {
                if (critical_only) break;
                return error.MissingMedicine;
            }
            const previous_hp = member.hp;
            _ = try state.tickWithFieldEvents(confirm, .{});
            _ = try state.tickWithFieldEvents(confirm, .{});
            try std.testing.expectEqual(.item_target, state.menu.phase);
            const hops = (target + state.combat.partyCount() - owner) % state.combat.partyCount();
            for (0..hops) |_| _ = try state.tickWithFieldEvents(.{ .field = .{ .menu_direction = .down } }, .{});
            _ = try state.tickWithFieldEvents(confirm, .{});
            try std.testing.expect(member.hp > previous_hp);
            _ = try state.tickWithFieldEvents(.{ .field = .{ .cancel = true } }, .{});
        }
    }
    _ = try state.tickWithFieldEvents(.{ .menu = true }, .{});
}

fn summitInput(combat: *const battle.State) battle.Input {
    const sydonia = 1;
    switch (combat.phase) {
        .intro, .confirm_round, .victory => return .{ .confirm = true },
        .battle_menu => return if (combat.selection == 0) .{ .confirm = true } else .{ .up = true },
        .command, .item, .item_target => {
            const has_medicine = for (combat.progress.party.at(combat.actor).inventory.slots, 0..) |entry, slot| {
                if (entry != null and entry.?.id == .medicine and combat.canSelectItem(combat.actor, slot)) break slot;
            } else null;
            var recipient: ?usize = null;
            if (has_medicine != null) for (combat.progress.party.items(), 0..) |member, i| {
                if (!combat.participates(i) or member.hp > 14 or member.max_hp - member.hp < 20) continue;
                const already_covered = for (combat.actions) |prior| {
                    if (prior != null and prior.? == .item and prior.?.item.target == i) break true;
                } else false;
                if (already_covered) continue;
                if (recipient == null or member.hp < combat.progress.party.at(recipient.?).hp) recipient = i;
            };
            if (combat.phase == .command) {
                const desired: @TypeOf(combat.picker.selected) = if (recipient != null) .item else if (combat.firstAttackTarget(combat.actor) != null) .attack else .defend;
                return if (combat.picker.selected == desired) .{ .confirm = true } else .{ .down = true };
            }
            if (combat.phase == .item) return if (combat.selection == has_medicine.?) .{ .confirm = true } else .{ .down = true };
            return if (combat.selection == recipient.?) .{ .confirm = true } else .{ .right = true };
        },
        .target => return if (combat.selection == sydonia or !combat.canSelectTarget(sydonia)) .{ .confirm = true } else .{ .right = true },
        .loot => return .{ .cancel = true },
        .confirm_leave_loot => return if (combat.yes) .{ .confirm = true } else .{ .right = true },
        else => return .{},
    }
}

fn strongestDamageSpellTier(combat: *const battle.State, include_source_rules: bool) ?usize {
    const rune = combat.rune(combat.actor) orelse return null;
    var tier: usize = rune.spells.len;
    while (tier > 0) {
        tier -= 1;
        const index = rune.spells[tier] orelse continue;
        const spell = combat.content.systems.?.spells[index];
        if (spell.allies or !combat.canSelectSpell(index)) continue;
        if (spell.kind == .damage) return tier;
        if (!include_source_rules) continue;
        const host = combat.integrationHost() orelse continue;
        const rule = combat.spellRuleIndex(host, index) orelse continue;
        for (host.spellRules().spells[rule].steps) |step| {
            if (std.mem.eql(u8, step.op, "damage")) return tier;
        }
    }
    return null;
}

fn forestCombatInput(combat: *const battle.State) battle.Input {
    return switch (combat.phase) {
        .command => blk: {
            const desired: @TypeOf(combat.picker.selected) = if (strongestDamageSpellTier(combat, false) != null)
                .rune
            else if (combat.firstAttackTarget(combat.actor) != null)
                .attack
            else
                .defend;
            break :blk if (combat.picker.selected == desired) .{ .confirm = true } else .{ .down = true };
        },
        .spell => if (strongestDamageSpellTier(combat, false)) |tier|
            if (combat.selection == tier) .{ .confirm = true } else .{ .down = true }
        else
            .{ .cancel = true },
        .target, .spell_target => .{ .confirm = true },
        else => summitInput(combat),
    };
}

fn regionEEncounter(encounter: []const u8) bool {
    return std.mem.startsWith(u8, encounter, "area_e_") or
        std.mem.startsWith(u8, encounter, "ve2_dir_") or std.mem.startsWith(u8, encounter, "ve3_dir_");
}

fn storyBattleMatch(encounter: battle.Encounter, area: []const u8, enemy_count: usize) bool {
    return !encounter.escape_allowed and encounter.enemies.len == enemy_count and
        std.mem.startsWith(u8, encounter.id, area) and std.mem.startsWith(u8, encounter.id[area.len..], "_dir_");
}

/// Directory offsets move between releases and titles are localized. Find the
/// expected formation independently of the encounter selected by the field
/// script using its area, un-escapable story flag, and formation shape, and
/// require a unique catalogue match.
pub fn storyBattleId(state: *const journey.State, expected: struct { area: []const u8, enemy_count: usize, guards: ?enum { uniform, mixed } = null }) ![]const u8 {
    var found: ?[]const u8 = null;
    for (state.combat.content.encounters) |encounter| {
        if (!storyBattleMatch(encounter, expected.area, expected.enemy_count)) continue;
        if (expected.guards) |formation| {
            const enemies = encounter.enemies;
            if (enemies.len != 3 or !std.mem.eql(u8, enemies[1], enemies[2])) continue;
            if (std.mem.eql(u8, enemies[0], enemies[1]) != (formation == .uniform)) continue;
        }
        if (found != null) return error.AmbiguousStoryBattle;
        found = encounter.id;
    }
    return found orelse error.MissingStoryBattle;
}

fn travelCombatInput(combat: *const battle.State) battle.Input {
    const formation = combat.content.encounters[combat.encounter];
    const encounter = formation.id;
    const palace_guards = std.mem.startsWith(u8, encounter, "vad_dir_");
    const golden_hydra = storyBattleMatch(formation, "vzv", 3);
    const neclord = storyBattleMatch(formation, "ve3", 1);
    const crystal_core = storyBattleMatch(formation, "vf2", 1);
    const moravia = std.mem.startsWith(u8, encounter, "vh1_dir_") or std.mem.startsWith(u8, encounter, "area_h_");
    const fortress = std.mem.startsWith(u8, encounter, "vs1_dir_");
    const pirates = storyBattleMatch(formation, "vb8", 3);
    const region_e = regionEEncounter(encounter);
    const region_f = std.mem.startsWith(u8, encounter, "area_f_");
    const region_d = std.mem.startsWith(u8, encounter, "area_d_");
    const late_encounter = crystal_core or moravia or fortress or pirates or palace_guards or
        storyBattleMatch(formation, "vac", 1) or golden_hydra;
    switch (combat.phase) {
        .command, .spell, .item, .item_target, .target, .spell_target => {},
        .battle_menu => return if (combat.selection == 0) .{ .confirm = true } else .{ .up = true },
        else => return summitInput(combat),
    }
    var awake: usize = 0;
    for (0..combat.enemyCount()) |enemy| {
        if (combat.enemy_hp[enemy] > 0 and combat.asleep[combat.partyCount() + enemy] == 0) awake += 1;
    }
    const fire_spear_route = std.mem.startsWith(u8, encounter, "area_g_") or std.mem.startsWith(u8, encounter, "vg2_dir_");
    const prefer_group_damage = palace_guards or ((fire_spear_route or region_d or region_e or region_f or moravia or pirates or golden_hydra) and awake > 1) or
        std.mem.eql(u8, encounter, "vb3_wheel_monster") or
        storyBattleMatch(formation, "vb3", 6);
    var group_spell: ?usize = null;
    var spell_tier: ?usize = null;
    if (combat.rune(combat.actor)) |rune| {
        const charges = combat.progress.party.at(combat.actor).rune_charges;
        const use_death_magic = palace_guards or moravia or
            (charges[0] == 0 and charges[1] == 0 and for (0..combat.enemyCount()) |slot| {
                if (combat.enemy_hp[slot] > 0 and !(combat.enemy(slot).death_immune orelse false)) break true;
            } else false);
        if (prefer_group_damage) for (rune.spells, 0..) |entry, tier| {
            const index = entry orelse continue;
            const spell = combat.content.systems.?.spells[index];
            if (spell.group and !spell.allies and combat.canSelectSpell(index) and
                (spell.kind == .damage or std.mem.eql(u8, spell.id, "spell_26") or
                    (use_death_magic and std.mem.eql(u8, spell.id, "spell_27")))) group_spell = tier;
        };
        for (rune.spells, 0..) |entry, tier| if (entry) |index| {
            if (combat.content.systems.?.spells[index].kind == .sleep and combat.enemyCount() >= 4 and awake >= 3 and combat.canSelectSpell(index)) {
                spell_tier = tier;
                break;
            }
        };
        if (spell_tier == null) spell_tier = strongestDamageSpellTier(combat, late_encounter or region_d or region_e or region_f);
        if (spell_tier == null and std.mem.eql(u8, rune.id, "soul_eater")) {
            const stranded_vs_mortal = combat.firstAttackTarget(combat.actor) == null and for (0..combat.enemyCount()) |slot| {
                if (combat.enemy_hp[slot] > 0 and !(combat.enemy(slot).death_immune orelse false)) break true;
            } else false;
            if (!late_encounter or palace_guards or moravia or stranded_vs_mortal) {
                if (rune.spells[0]) |index| if (combat.canSelectSpell(index)) {
                    spell_tier = 0;
                };
                if (spell_tier == null and stranded_vs_mortal) {
                    if (rune.spells[2]) |index| if (combat.canSelectSpell(index)) {
                        spell_tier = 2;
                    };
                }
            }
        }
        if (group_spell != null and !((pirates or golden_hydra) and spell_tier == 3)) spell_tier = group_spell;
        if (golden_hydra and (std.mem.eql(u8, rune.id, "fire") or std.mem.eql(u8, rune.id, "rage"))) {
            spell_tier = null;
            group_spell = null;
        }
        if (neclord and !std.mem.eql(u8, rune.id, "soul_eater")) spell_tier = null;
    }
    var medicine: ?usize = null;
    for (combat.progress.party.at(combat.actor).inventory.slots, 0..) |entry, slot| {
        const item = entry orelse continue;
        if (!combat.canSelectItem(combat.actor, slot)) continue;
        if ((late_encounter or region_e or region_f) and item.id == .mega_medicine) {
            medicine = slot;
            break;
        }
        if (item.id == .medicine and medicine == null) {
            medicine = slot;
            if (!golden_hydra and !region_e and !crystal_core and !moravia and !fortress) break;
        }
    }
    var recipient: ?usize = null;
    if (medicine != null) for (combat.progress.party.items(), 0..) |member, index| {
        if (!combat.participates(index) or member.max_hp - member.hp < 20 or @as(u32, member.hp) * 4 >= @as(u32, member.max_hp) * 3) continue;
        const covered = for (combat.actions) |action| {
            if (action != null and action.? == .item and action.?.item.target == index) break true;
        } else false;
        if (!covered and (recipient == null or member.hp < combat.progress.party.at(recipient.?).hp)) recipient = index;
    };
    // Brace against the opening attacks while Odessa puts a large group to sleep.
    const brace = combat.round == 1 and combat.enemyCount() >= 4 and for (combat.progress.party.items(), 0..) |member, index| {
        const rune = combat.rune(index) orelse continue;
        if (combat.participates(index) and combat.asleep[index] == 0 and !combat.rune_blocked[index] and
            std.mem.eql(u8, rune.id, "wind") and member.rune_charges[0] > 0) break true;
    } else false;
    return switch (combat.phase) {
        .battle_menu => if (combat.selection == 0) .{ .confirm = true } else .{ .up = true },
        .command => blk: {
            const casting_control = if (spell_tier) |tier| control: {
                const spell = combat.content.systems.?.spells[combat.rune(combat.actor).?.spells[tier].?];
                break :control spell.kind == .sleep or ((palace_guards or moravia) and std.mem.eql(u8, spell.id, "spell_25"));
            } else false;
            const can_attack = combat.firstAttackTarget(combat.actor) != null;
            const ranged_attack = palace_guards and can_attack and combat.weaponRange(combat.actor) == .long;
            const judgment = (golden_hydra or crystal_core or fortress or pirates) and spell_tier == 3 and combat.hasRune(combat.actor, "soul_eater");
            const desired: @TypeOf(combat.picker.selected) = if (casting_control or group_spell != null or judgment) .rune else if (recipient != null and !ranged_attack) .item else if (brace) .defend else if (spell_tier != null) .rune else if (can_attack) .attack else .defend;
            break :blk if (combat.picker.selected == desired) .{ .confirm = true } else .{ .down = true };
        },
        .spell => if (spell_tier) |tier| if (combat.selection == tier) .{ .confirm = true } else .{ .down = true } else .{ .cancel = true },
        .item => if (combat.selection == medicine.?) .{ .confirm = true } else .{ .down = true },
        .item_target => if (combat.selection == recipient.?) .{ .confirm = true } else .{ .right = true },
        .target, .spell_target => blk: {
            const deadly_fingertips = combat.phase == .spell_target and
                std.mem.eql(u8, combat.content.systems.?.spells[combat.spell_slot].id, "spell_25");
            var target: ?usize = null;
            for (0..combat.enemyCount()) |index| {
                if (!combat.canSelectTarget(index)) continue;
                if (deadly_fingertips and (combat.enemy(index).death_immune orelse false)) continue;
                if (target) |prior| {
                    if (deadly_fingertips) {
                        if (palace_guards and combat.enemyRow(index) != combat.enemyRow(prior)) {
                            if (combat.enemyRow(index) == .back) target = index;
                            continue;
                        }
                        if (combat.enemy(index).stats.attack > combat.enemy(prior).stats.attack) target = index;
                        continue;
                    }
                    const awake_target = combat.asleep[combat.partyCount() + index] == 0;
                    const awake_prior = combat.asleep[combat.partyCount() + prior] == 0;
                    if (awake_target != awake_prior) {
                        if (awake_target) target = index;
                        continue;
                    }
                    // Leave front targets for short and medium weapons when a rear target is reachable.
                    if (combat.enemyRow(index) != combat.enemyRow(prior)) {
                        if (combat.enemyRow(index) == .back) target = index;
                        continue;
                    }
                    if (combat.enemy_hp[index] >= combat.enemy_hp[prior]) continue;
                }
                target = index;
            }
            break :blk if (target == null or combat.selection == target.?) .{ .confirm = true } else .{ .right = true };
        },
        else => summitInput(combat),
    };
}

pub fn arrangeEarlyBattleParty(state: *journey.State) !void {
    const viktor_in_back = state.combat.partyRow(3) == .back;
    const cleo_in_front = state.combat.partyRow(2) == .front;
    if (!viktor_in_back and !cleo_in_front) return;
    const from = state.combat.formationSlot(if (viktor_in_back) 3 else 2);
    const to = if (viktor_in_back)
        (if (cleo_in_front) state.combat.formationSlot(2) else 1)
    else
        3;
    try swapFieldFormation(state, from, to);
}

pub fn swapFieldFormation(state: *journey.State, from: usize, to: usize) !void {
    _ = try state.tickWithFieldEvents(.{ .menu = true }, .{});
    try std.testing.expectEqual(.root, state.menu.phase);
    while (state.menu.selected != .formation) _ = try state.tickWithFieldEvents(.{ .field = .{ .menu_direction = .down } }, .{});
    _ = try state.tickWithFieldEvents(.{ .field = .{ .action = true } }, .{});
    try std.testing.expectEqual(.formation, state.menu.phase);
    while (state.menu.member != from) _ = try state.tickWithFieldEvents(.{ .right = true }, .{});
    _ = try state.tickWithFieldEvents(.{ .field = .{ .action = true } }, .{});
    while (state.menu.target != to) _ = try state.tickWithFieldEvents(.{ .right = true }, .{});
    _ = try state.tickWithFieldEvents(.{ .field = .{ .action = true } }, .{});
    _ = try state.tickWithFieldEvents(.{ .menu = true }, .{});
}

pub fn finishBattleWithInput(state: *journey.State, strategy: enum { free_will, defend, guard_second_round, summit, forest, travel, retreat, retreat_or_win, scripted_loss }) !void {
    const encounter = state.combat.content.encounters[state.combat.encounter].id;
    var entry_hp: [6]u16 = @splat(0);
    var entry_charges: [6][4]u16 = @splat(@splat(0));
    for (state.combat.progress.party.items(), 0..) |member, slot| {
        entry_hp[slot] = member.hp;
        entry_charges[slot] = member.rune_charges;
    }
    const menu_selection: usize = switch (strategy) {
        .free_will => 3,
        .retreat, .retreat_or_win => 1,
        else => 0,
    };
    const outcome: @TypeOf(state.combat.phase) = switch (strategy) {
        .retreat, .retreat_or_win => .escaped,
        .scripted_loss => .defeat,
        else => .victory,
    };
    for (0..40000) |_| {
        const fight_instead = strategy == .retreat_or_win and (state.combat.round >= 3 or for (state.combat.progress.party.items(), 0..) |member, slot| {
            if (state.combat.participates(slot) and @as(u32, member.hp) * 5 < @as(u32, member.max_hp) * 3) break true;
        } else false);
        const input: battle.Input = switch (strategy) {
            .summit => summitInput(&state.combat),
            .forest => forestCombatInput(&state.combat),
            .travel => travelCombatInput(&state.combat),
            .retreat_or_win => if (fight_instead) travelCombatInput(&state.combat) else switch (state.combat.phase) {
                .battle_menu => if (state.combat.selection == menu_selection) .{ .confirm = true } else .{ .down = true },
                .intro, .confirm_round, .victory, .escaped, .defeat => .{ .confirm = true },
                .loot => .{ .cancel = true },
                .confirm_leave_loot => if (state.combat.yes) .{ .confirm = true } else .{ .right = true },
                .entering, .resolving => .{},
                else => travelCombatInput(&state.combat),
            },
            else => switch (state.combat.phase) {
                .battle_menu => if (state.combat.selection == menu_selection) .{ .confirm = true } else .{ .down = true },
                .command => if (state.combat.picker.selected == .defend) .{ .confirm = true } else .{ .down = true },
                .intro, .confirm_round, .victory, .escaped, .defeat => .{ .confirm = true },
                .loot => .{ .cancel = true },
                .confirm_leave_loot => if (state.combat.yes) .{ .confirm = true } else .{ .right = true },
                .entering, .resolving => .{},
                else => break,
            },
        };
        _ = try state.tickWithFieldEvents(.{}, input);
        if (state.mode == .field and (state.combat.phase == outcome or (strategy == .retreat_or_win and state.combat.phase == .victory))) return;
        if ((state.mode != .battle and !(strategy == .scripted_loss and state.mode == .defeat)) or
            state.combat.presentation_refusal.len != 0) break;
    }
    std.debug.print("Combat input stopped at {s}, round {d}, phase {s}: {s}\n", .{
        encounter, state.combat.round, @tagName(state.combat.phase), state.combat.presentation_refusal,
    });
    if (state.combat.coordinator) |clock| std.debug.print("  Turn coordinator {s} at update {d}, owner {d}, action {any}\n", .{
        @tagName(clock.stage), clock.elapsed, clock.current_actor, clock.cached,
    });
    if (state.combat.active) |effect| std.debug.print("  Active {s} from {d} to {d}\n", .{
        @tagName(effect.kind), effect.actor, effect.target,
    });
    if (state.combat.active) |effect| if (effect.kind == .cast) {
        std.debug.print("  Casting {s} at update {d}\n", .{ state.combat.content.systems.?.spells[effect.spell].name, state.combat.effectTicks() });
    };
    for (state.combat.progress.party.items(), 0..) |member, slot| {
        std.debug.print("  {s}: level {d}, HP {d}/{d}, {s}; entered with {d} HP and rune charges {any}\n", .{
            member.id, state.combat.characterAt(slot).level, member.hp, member.max_hp, @tagName(member.status), entry_hp[slot], entry_charges[slot],
        });
    }
    for (state.combat.enemy_hp[0..state.combat.enemyCount()], 0..) |hp, slot| {
        if (hp > 0) std.debug.print("  Enemy slot {d}: {d} HP remaining\n", .{ slot, hp });
    }
    return error.UnexpectedBattleOutcome;
}

pub fn finishCampaignWar(state: *journey.State, scenario: []const u8, expected: journey.war.Outcome) !void {
    try std.testing.expectEqual(journey.Mode.war, state.mode);
    try std.testing.expectEqualStrings(scenario, state.active_war.?.session.engine.scenario.id);
    const garan = std.mem.eql(u8, scenario, "garan");
    const scarleticia = std.mem.eql(u8, scenario, "scarleticia_antidote");
    var finished = false;
    for (0..20000) |tick| {
        if (state.active_war == null) break;
        const session = &state.active_war.?.session;
        const engine = &session.engine;
        if (engine.result) |result| {
            try std.testing.expectEqual(expected, result.outcome);
            finished = true;
        }
        if (engine.phase == .player_command and (garan or scarleticia)) {
            if (tick % 2 != 0) {
                _ = try state.tickWithFieldEvents(.{}, .{});
                continue;
            }
            const order: [2]u8 = if (scarleticia)
                // Merchants cut enemy strength without exposing the army to Milich's magic.
                .{ 3, 35 }
            else if (engine.scouted_attack) |attack|
                (if (engine.scenario.attacks[attack].flags & 3 == 1) .{ 2, 27 } else .{ 0, 18 })
            else if (engine.team_alive[33])
                .{ 3, 33 }
            else
                .{ 2, 27 };
            const category_selected = order[0] == session.command_index;
            _ = try state.tickWithFieldEvents(.{
                .field = .{ .menu_direction = if (category_selected) null else .down },
                .right = category_selected and order[1] != engine.selected_index,
            }, .{ .confirm = category_selected and order[1] == engine.selected_index });
            continue;
        }
        const confirm = switch (engine.phase) {
            .scripted => engine.script.?.phase == engine.scenario.lifecycle.wait_phase,
            .player_command => tick % 2 == 0,
            .result => true,
            else => false,
        };
        _ = try state.tickWithFieldEvents(.{}, .{ .confirm = confirm });
    }
    try std.testing.expect(finished);
    try std.testing.expectEqual(journey.Mode.field, state.mode);
    try std.testing.expect(state.active_war == null and state.scripted_battle == null);
    if (state.field_event != null) _ = try drainFieldEvent(state, &.{});
}

pub fn visibleDuelCommand(duel: *const journey.duel.State) !journey.duel.Command {
    const cue = duel.cue();
    for (duel.duel.cues) |row| {
        for (row, std.enums.values(journey.duel.Command)) |line, command| {
            if (std.mem.eql(u8, cue, line)) return command;
        }
    }
    return error.UnrecognizedDuelCue;
}

fn chooseDuelCounter(opponent: journey.duel.Command, win: bool) journey.duel.Command {
    return if (win) switch (opponent) {
        .attack => .desperate_attack,
        .defend => .attack,
        .desperate_attack => .defend,
    } else switch (opponent) {
        .attack => .defend,
        .defend => .desperate_attack,
        .desperate_attack => .defend,
    };
}

pub fn playActiveDuel(state: *journey.State, duel_id: []const u8, win: bool, choices: []const u8) !journey.duel.Outcome {
    try std.testing.expectEqual(journey.Mode.duel, state.mode);
    try std.testing.expectEqualStrings(duel_id, state.active_duel.?.state.duel.id);
    errdefer if (state.active_duel) |active| {
        std.debug.print("Duel {s} stopped in round {d}, fighters {any}\n", .{ duel_id, active.state.round, active.state.fighters });
    };
    var outcome: ?journey.duel.Outcome = null;
    for (0..4096) |_| {
        if (state.mode != .duel) break;
        const active = &(state.active_duel orelse return error.MissingActiveDuel);
        switch (active.state.phase) {
            .choosing => {
                const cue = try visibleDuelCommand(&active.state);
                const player = active.state.fighters[0];
                const opponent = active.state.fighters[1];
                const attack_damage = @max(@as(i32, player.attack) - @as(i32, opponent.defense), 1);
                const vs_teo = std.mem.eql(u8, duel_id, "pahn_teo") or std.mem.eql(u8, duel_id, "shu_teo");
                const hit = @max(@as(i32, opponent.attack) - @as(i32, player.defense), 1);
                const max_incoming = hit + @as(i32, if (hit >= 100) 9 else 0);
                const cannot_trade = win and vs_teo and cue == .attack and player.hp <= max_incoming;
                const finishing_attack = win and vs_teo and attack_damage >= opponent.hp;
                try state.chooseDuelCommand(if (cannot_trade) .defend else if (finishing_attack) .attack else chooseDuelCounter(cue, win));
            },
            .finished => {
                outcome = active.state.outcome;
                _ = try state.tickWithFieldEvents(.{}, .{ .confirm = true });
            },
            else => {
                _ = try state.tickWithFieldEvents(.{}, .{});
            },
        }
    } else return error.DuelTimeout;
    if (state.field_event != null and state.mode == .field) {
        _ = try drainFieldEvent(state, choices);
    }
    const result = outcome orelse return error.MissingDuelOutcome;
    if (result == .victory or !win) {
        try std.testing.expectEqual(journey.Mode.field, state.mode);
    } else {
        try std.testing.expect(state.mode == .field or state.mode == .game_over);
    }
    try std.testing.expect(state.active_duel == null and (state.mode == .game_over or state.scripted_battle == null));
    return result;
}

pub fn finishActiveDuel(state: *journey.State, duel_id: []const u8, win: bool, choices: []const u8) !void {
    const expected: journey.duel.Outcome = if (win) .victory else .defeat;
    try std.testing.expectEqual(expected, try playActiveDuel(state, duel_id, win, choices));
}

pub fn finishContinuousBattle(state: *journey.State) !void {
    const encounter = state.combat.content.encounters[state.combat.encounter].id;
    const post_neclord = (std.mem.startsWith(u8, encounter, "ve2_dir_") or std.mem.startsWith(u8, encounter, "ve3_dir_")) and
        (state.field_state.progress.story.scenario.?.scenario[206] & 16 != 0);
    const hero_charges = state.combat.progress.party.at(0).rune_charges;
    const hero_has_magic = hero_charges[0] + hero_charges[1] + hero_charges[2] + hero_charges[3] > 0;
    const let_go = state.combat.canLetGo();
    const train_region_e = !post_neclord and regionEEncounter(encounter) and
        (!std.mem.startsWith(u8, encounter, "ve2_dir_") or hero_has_magic) and
        (!std.mem.startsWith(u8, encounter, "area_e_") or !let_go);
    const train = train_region_e or
        std.mem.startsWith(u8, encounter, "vh1_dir_") or
        (std.mem.startsWith(u8, encounter, "area_h_") and !let_go) or
        !state.combat.canEscape();
    try finishBattleWithInput(state, if (state.scripted_battle != null or train) .travel else .retreat_or_win);
}
