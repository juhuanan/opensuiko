//! Unified mid-battle scripting engine for Suikoden I & II encounters.
//!
//! Supports round-based triggers, HP-threshold phase shifts, mid-battle
//! dialogue overlays, boss invulnerability locks (e.g. Neclord before the
//! Star Dragon Sword), scripted heals/strikes, and forced battle endings
//! (story retreat / unwinnable boss transitions).
const std = @import("std");

pub const max_rules = 16;

pub const Dialogue = struct {
    speaker: []const u8,
    text: []const u8,
};

pub const EndOutcome = enum {
    victory,
    defeat,
    escaped,
};

pub const Trigger = union(enum) {
    battle_start,
    round_start: u32,
    enemy_hp_at_most: struct {
        slot: ?usize = null,
        percent: u8,
    },
    party_hp_at_most: struct {
        slot: ?usize = null,
        percent: u8,
    },
    /// Fires once all enemy slots other than `protected_slot` are defeated (e.g. Beast Rune legs/head down).
    other_enemies_down: usize,
    flag_set: u8,
};

pub const Action = union(enum) {
    dialogue: Dialogue,
    end_battle: EndOutcome,
    set_enemy_invincible: struct {
        slot: ?usize = null,
        invincible: bool,
    },
    heal_party: u16,
    heal_enemy: struct {
        slot: usize,
        amount: u16,
    },
    damage_party: struct {
        slot: ?usize = null,
        amount: u16,
        non_lethal: bool = true,
    },
    /// Multi-party boss relay (e.g. 3-party Luca Blight battle): restores party wave & announces next squad.
    swap_boss_wave: struct {
        wave_index: u8,
        speaker: []const u8,
        announcement: []const u8,
    },
    set_flag: u8,
};

pub const Rule = struct {
    trigger: Trigger,
    action: Action,
    once: bool = true,
    requires_flag: ?u8 = null,
};

pub const Runner = struct {
    rules: [max_rules]Rule = undefined,
    rule_count: u8 = 0,
    fired_mask: u32 = 0,
    flags: u32 = 0,
    enemy_invincible: [6]bool = @splat(false),
    active_dialogue: ?Dialogue = null,
    boss_wave: u8 = 1,
    started: bool = false,

    pub fn clear(self: *Runner) void {
        self.rule_count = 0;
        self.resetRun();
    }

    pub fn resetRun(self: *Runner) void {
        self.fired_mask = 0;
        self.flags = 0;
        self.enemy_invincible = @splat(false);
        self.active_dialogue = null;
        self.boss_wave = 1;
        self.started = false;
    }

    pub fn addRule(self: *Runner, rule: Rule) bool {
        if (self.rule_count >= max_rules) return false;
        self.rules[self.rule_count] = rule;
        self.rule_count += 1;
        return true;
    }

    pub fn hasFlag(self: *const Runner, bit: u8) bool {
        if (bit >= 32) return false;
        return (self.flags & (@as(u32, 1) << @intCast(bit))) != 0;
    }

    pub fn setFlag(self: *Runner, bit: u8) void {
        if (bit < 32) self.flags |= (@as(u32, 1) << @intCast(bit));
    }

    pub fn enforceInvincibility(self: *const Runner, state: anytype) void {
        for (0..state.enemyCount()) |slot| {
            if (self.enemy_invincible[slot] and state.enemy_hp[slot] == 0) {
                state.enemy_hp[slot] = 1;
            }
        }
    }

    /// Evaluates battle script rules and handles mid-battle dialogue dismissal.
    /// Returns `true` when the script owns the tick and normal battle controls pause.
    pub fn tick(self: *Runner, state: anytype, input: anytype) bool {
        if (self.rule_count == 0) return false;
        self.enforceInvincibility(state);

        if (self.active_dialogue != null) {
            if (input.confirm or input.cancel) {
                self.active_dialogue = null;
                // Continue evaluating chained rules on the next tick.
            }
            return true;
        }

        if (state.phase == .entering or state.phase == .victory or state.phase == .defeat or state.phase == .escaped) {
            return false;
        }

        var idx: usize = 0;
        while (idx < self.rule_count) : (idx += 1) {
            const bit: u32 = @as(u32, 1) << @intCast(idx);
            const rule = self.rules[idx];
            if (rule.once and (self.fired_mask & bit) != 0) continue;
            if (rule.requires_flag) |req| {
                if (!self.hasFlag(req)) continue;
            }
            if (!matchesTrigger(self, state, rule.trigger)) continue;

            if (rule.once) self.fired_mask |= bit;
            if (executeAction(self, state, rule.action)) {
                return true;
            }
        }
        self.started = true;
        return false;
    }

    fn matchesTrigger(self: *const Runner, state: anytype, trigger: Trigger) bool {
        return switch (trigger) {
            .battle_start => !self.started and state.round == 1,
            .round_start => |r| state.round >= r and (state.phase == .battle_menu or state.phase == .command),
            .enemy_hp_at_most => |cond| blk: {
                const count = state.enemyCount();
                if (cond.slot) |slot| {
                    if (slot >= count) break :blk false;
                    const max_hp = @max(@as(u16, 1), state.enemy(slot).max_hp);
                    break :blk @as(u32, state.enemy_hp[slot]) * 100 <= @as(u32, max_hp) * cond.percent;
                }
                for (0..count) |slot| {
                    const max_hp = @max(@as(u16, 1), state.enemy(slot).max_hp);
                    if (@as(u32, state.enemy_hp[slot]) * 100 <= @as(u32, max_hp) * cond.percent) break :blk true;
                }
                break :blk false;
            },
            .party_hp_at_most => |cond| blk: {
                const count = state.partyCount();
                if (cond.slot) |slot| {
                    if (slot >= count) break :blk false;
                    const m = state.progress.party.at(slot);
                    const max_hp = @max(@as(u16, 1), m.max_hp);
                    break :blk @as(u32, m.hp) * 100 <= @as(u32, max_hp) * cond.percent;
                }
                var cur: u32 = 0;
                var max_total: u32 = 0;
                for (0..count) |slot| {
                    const m = state.progress.party.at(slot);
                    cur += m.hp;
                    max_total += @max(@as(u16, 1), m.max_hp);
                }
                break :blk max_total > 0 and cur * 100 <= max_total * cond.percent;
            },
            .other_enemies_down => |protected_slot| blk: {
                const count = state.enemyCount();
                if (count <= 1 or protected_slot >= count) break :blk false;
                for (0..count) |slot| {
                    if (slot == protected_slot) continue;
                    if (state.enemy_hp[slot] > 0) break :blk false;
                }
                break :blk true;
            },
            .flag_set => |bit| self.hasFlag(bit),
        };
    }

    fn executeAction(self: *Runner, state: anytype, action: Action) bool {
        switch (action) {
            .dialogue => |dlg| {
                self.active_dialogue = dlg;
                return true;
            },
            .end_battle => |outcome| {
                state.phase = switch (outcome) {
                    .victory => .victory,
                    .defeat => .defeat,
                    .escaped => .escaped,
                };
                return true;
            },
            .set_enemy_invincible => |cfg| {
                if (cfg.slot) |slot| {
                    if (slot < self.enemy_invincible.len) self.enemy_invincible[slot] = cfg.invincible;
                } else {
                    self.enemy_invincible = @splat(cfg.invincible);
                }
                return false;
            },
            .heal_party => |amt| {
                for (0..state.partyCount()) |slot| {
                    const m = state.progress.party.at(slot);
                    if (m.hp > 0) {
                        m.hp = if (amt == 0) m.max_hp else @min(m.max_hp, m.hp +| amt);
                    }
                }
                return false;
            },
            .heal_enemy => |cfg| {
                if (cfg.slot < state.enemyCount()) {
                    const max_hp = state.enemy(cfg.slot).max_hp;
                    state.enemy_hp[cfg.slot] = if (cfg.amount == 0) max_hp else @min(max_hp, state.enemy_hp[cfg.slot] +| cfg.amount);
                }
                return false;
            },
            .damage_party => |cfg| {
                for (0..state.partyCount()) |slot| {
                    if (cfg.slot != null and cfg.slot.? != slot) continue;
                    const m = state.progress.party.at(slot);
                    if (m.hp == 0) continue;
                    if (cfg.non_lethal) {
                        m.hp = if (m.hp > cfg.amount) m.hp - cfg.amount else 1;
                    } else {
                        m.hp -|= cfg.amount;
                    }
                }
                return false;
            },
            .swap_boss_wave => |cfg| {
                self.boss_wave = cfg.wave_index;
                const count = state.partyCount();
                for (0..count) |slot| {
                    const m = state.progress.party.at(slot);
                    m.hp = m.max_hp;
                    if (@hasField(@TypeOf(m.*), "rune_charges") and @hasField(@TypeOf(m.*), "max_rune_charges")) {
                        m.rune_charges = m.max_rune_charges;
                    }
                    if (@hasField(@TypeOf(m.*), "status")) {
                        m.status = .healthy;
                    }
                }
                if (@hasField(@TypeOf(state.*), "formation") and count >= 2) {
                    // Rotate front/back rows for the incoming wave's fresh vanguard.
                    const half = @min(@as(usize, 3), count / 2);
                    for (0..half) |i| {
                        state.formation.swap(i, count - 1 - i);
                    }
                }
                self.active_dialogue = .{ .speaker = cfg.speaker, .text = cfg.announcement };
                return true;
            },
            .set_flag => |bit| {
                self.setFlag(bit);
                return false;
            },
        }
    }
};

/// Attach authentic Suikoden I boss battle scripts (e.g. Neclord invulnerability
/// until the Star Dragon Sword is present, plus opening/HP-phase boss dialogue).
pub fn attachS1BossScript(runner: *Runner, encounter_id: []const u8, has_star_dragon_sword: bool) void {
    runner.clear();
    if (std.mem.indexOf(u8, encounter_id, "neclord") != null) {
        if (!has_star_dragon_sword) {
            _ = runner.addRule(.{
                .trigger = .battle_start,
                .action = .{ .set_enemy_invincible = .{ .slot = 0, .invincible = true } },
            });
            _ = runner.addRule(.{
                .trigger = .battle_start,
                .action = .{ .dialogue = .{ .speaker = "Neclord", .text = "Fools! No ordinary blade can harm my immortal flesh!" } },
            });
            _ = runner.addRule(.{
                .trigger = .{ .round_start = 3 },
                .action = .{ .dialogue = .{ .speaker = "Neclord", .text = "Enough games! Begone from my castle!" } },
            });
            _ = runner.addRule(.{
                .trigger = .{ .round_start = 3 },
                .action = .{ .end_battle = .escaped },
            });
        } else {
            _ = runner.addRule(.{
                .trigger = .battle_start,
                .action = .{ .dialogue = .{ .speaker = "Neclord", .text = "Impossible... the Star Dragon Sword?!" } },
            });
        }
    } else if (std.mem.indexOf(u8, encounter_id, "kwanda") != null) {
        _ = runner.addRule(.{
            .trigger = .battle_start,
            .action = .{ .dialogue = .{ .speaker = "Kwanda Rosman", .text = "Pannu Yakuta will never fall to rebels!" } },
        });
    } else if (std.mem.indexOf(u8, encounter_id, "barbarossa") != null or std.mem.indexOf(u8, encounter_id, "hydra") != null) {
        _ = runner.addRule(.{
            .trigger = .battle_start,
            .action = .{ .dialogue = .{ .speaker = "Golden Hydra", .text = "The Sovereign Rune roars across Gregminster!" } },
        });
        _ = runner.addRule(.{
            .trigger = .{ .enemy_hp_at_most = .{ .slot = 0, .percent = 50 } },
            .action = .{ .dialogue = .{ .speaker = "Barbarossa", .text = "Witness the final power of the Empire!" } },
        });
    }
}

fn isExactRoom(room_id: []const u8, candidates: []const []const u8) bool {
    for (candidates) |cand| {
        if (std.mem.eql(u8, room_id, cand)) return true;
    }
    return false;
}

/// Attach authentic Suikoden II boss/story battle scripts by exact boss room or boss name.
pub fn attachS2BossScript(runner: *Runner, room_id: []const u8, boss_name: []const u8) void {
    runner.clear();
    if (isExactRoom(room_id, &.{ "va01_0", "va01_room_0" }) or std.mem.indexOf(u8, boss_name, "Rowd") != null) {
        // Opening Highland Camp ambush: Rowd + forced retreat to the cliff on round 2.
        _ = runner.addRule(.{
            .trigger = .battle_start,
            .action = .{ .dialogue = .{ .speaker = "Captain Rowd", .text = "Surround the Unicorn Brigade! Leave no survivors!" } },
        });
        _ = runner.addRule(.{
            .trigger = .{ .round_start = 2 },
            .action = .{ .dialogue = .{ .speaker = "Jowy", .text = "There are too many of them! Run for the cliff!" } },
        });
        _ = runner.addRule(.{
            .trigger = .{ .round_start = 2 },
            .action = .{ .end_battle = .escaped },
        });
    } else if (std.mem.indexOf(u8, boss_name, "Luca") != null or isExactRoom(room_id, &.{ "vg01_0", "vg05_0", "vg01_room_0" })) {
        // Iconic 3-Party Luca Blight battle relay (Flik's Squad -> Viktor's Squad -> Riou's Squad).
        _ = runner.addRule(.{
            .trigger = .battle_start,
            .action = .{ .dialogue = .{ .speaker = "Luca Blight", .text = "Die, pig!! (Party 1: Flik's Vanguard)" } },
        });
        _ = runner.addRule(.{
            .trigger = .{ .enemy_hp_at_most = .{ .slot = 0, .percent = 66 } },
            .action = .{ .swap_boss_wave = .{
                .wave_index = 2,
                .speaker = "Viktor",
                .announcement = "Fall back Flik! My squad takes the Mad Prince now! (Party 2: Viktor's Squad)",
            } },
        });
        _ = runner.addRule(.{
            .trigger = .{ .enemy_hp_at_most = .{ .slot = 0, .percent = 33 } },
            .action = .{ .swap_boss_wave = .{
                .wave_index = 3,
                .speaker = "Luca Blight",
                .announcement = "It took hundreds to kill me, but I killed humans by the thousands! (Party 3: Riou's Squad)",
            } },
        });
    } else if (std.mem.indexOf(u8, boss_name, "Neclord") != null or isExactRoom(room_id, &.{ "vi05_0", "vi06_0", "vi05_room_0" })) {
        _ = runner.addRule(.{
            .trigger = .battle_start,
            .action = .{ .dialogue = .{ .speaker = "Neclord", .text = "Again you dare challenge the lord of the night?" } },
        });
        _ = runner.addRule(.{
            .trigger = .{ .enemy_hp_at_most = .{ .slot = 0, .percent = 50 } },
            .action = .{ .dialogue = .{ .speaker = "Kahn", .text = "The Star Dragon Sword is breaking his barrier -- press the attack!" } },
        });
    } else if (std.mem.indexOf(u8, boss_name, "Culgan") != null or std.mem.indexOf(u8, boss_name, "Seed") != null or isExactRoom(room_id, &.{ "vc19_0", "vc19_1", "vc19_room_0" })) {
        _ = runner.addRule(.{
            .trigger = .battle_start,
            .action = .{ .dialogue = .{ .speaker = "Culgan & Seed", .text = "For Highland and His Majesty Jowy -- we will not yield!" } },
        });
    } else if (isExactRoom(room_id, &.{ "vc20_0", "vc20_1", "vc20_room_0" }) or std.mem.indexOf(u8, boss_name, "Beast") != null) {
        // 4-Part Beast Rune final boss: Core (slot 3) is shielded until Head & both Legs fall.
        _ = runner.addRule(.{
            .trigger = .battle_start,
            .action = .{ .set_enemy_invincible = .{ .slot = 3, .invincible = true } },
        });
        _ = runner.addRule(.{
            .trigger = .battle_start,
            .action = .{ .dialogue = .{ .speaker = "Beast Rune", .text = "The Silver Wolf awakens in L'Renouille! Destroy its head and limbs to expose the Rune Core!" } },
        });
        _ = runner.addRule(.{
            .trigger = .{ .other_enemies_down = 3 },
            .action = .{ .set_enemy_invincible = .{ .slot = 3, .invincible = false } },
        });
        _ = runner.addRule(.{
            .trigger = .{ .other_enemies_down = 3 },
            .action = .{ .set_flag = 1 },
        });
        _ = runner.addRule(.{
            .trigger = .{ .other_enemies_down = 3 },
            .action = .{ .dialogue = .{ .speaker = "Beast Rune", .text = "The Beast's shield shatters -- the Beast Core is exposed!" } },
        });
        _ = runner.addRule(.{
            .trigger = .{ .enemy_hp_at_most = .{ .slot = 3, .percent = 40 } },
            .requires_flag = 1,
            .action = .{ .dialogue = .{ .speaker = "Beast Rune", .text = "The Beast Rune unleashes its final wrath!" } },
        });
    } else {
        _ = runner.addRule(.{
            .trigger = .battle_start,
            .action = .{ .dialogue = .{ .speaker = boss_name, .text = "Prepare yourselves!" } },
        });
    }
}

test "battle script triggers dialogue, invincibility, HP threshold, and forced retreat" {
    const MockMember = struct { hp: u16, max_hp: u16 };
    const MockEnemy = struct { max_hp: u16 };
    const MockParty = struct {
        members: [2]MockMember,
        pub fn at(self: *@This(), idx: usize) *MockMember {
            return &self.members[idx];
        }
    };
    const MockState = struct {
        phase: enum { entering, battle_menu, command, resolving, victory, defeat, escaped } = .battle_menu,
        round: u32 = 1,
        enemy_hp: [6]u16 = .{ 100, 0, 0, 0, 0, 0 },
        enemies: [1]MockEnemy = .{.{ .max_hp = 100 }},
        progress: struct { party: MockParty } = .{ .party = .{ .members = .{ .{ .hp = 50, .max_hp = 50 }, .{ .hp = 40, .max_hp = 40 } } } },

        pub fn enemyCount(self: *const @This()) usize {
            return self.enemies.len;
        }
        pub fn enemy(self: *const @This(), idx: usize) MockEnemy {
            return self.enemies[idx];
        }
        pub fn partyCount(self: *const @This()) usize {
            return self.progress.party.members.len;
        }
    };
    const MockInput = struct { confirm: bool = false, cancel: bool = false };

    var st: MockState = .{};
    var runner: Runner = .{};
    try std.testing.expect(runner.addRule(.{
        .trigger = .battle_start,
        .action = .{ .set_enemy_invincible = .{ .slot = 0, .invincible = true } },
    }));
    try std.testing.expect(runner.addRule(.{
        .trigger = .battle_start,
        .action = .{ .dialogue = .{ .speaker = "Neclord", .text = "Your blades cannot harm me!" } },
    }));
    try std.testing.expect(runner.addRule(.{
        .trigger = .{ .enemy_hp_at_most = .{ .slot = 0, .percent = 50 } },
        .action = .{ .end_battle = .escaped },
    }));

    // Opening dialogue triggers and pauses combat
    try std.testing.expect(runner.tick(&st, MockInput{}));
    try std.testing.expect(runner.active_dialogue != null);
    try std.testing.expectEqualStrings("Neclord", runner.active_dialogue.?.speaker);
    try std.testing.expect(runner.enemy_invincible[0]);

    // Invincibility clamps 0 HP back to 1
    st.enemy_hp[0] = 0;
    try std.testing.expect(runner.tick(&st, MockInput{ .confirm = true }));
    try std.testing.expectEqual(@as(u16, 1), st.enemy_hp[0]);
    try std.testing.expect(runner.active_dialogue == null);

    // Next tick hits <=50% threshold and forces scripted escape
    try std.testing.expect(runner.tick(&st, MockInput{}));
    try std.testing.expectEqual(@TypeOf(st.phase).escaped, st.phase);
}

test "S2 3-party Luca Blight relay and 4-part Beast Rune core shield unlock cleanly" {
    const MockMember = struct { hp: u16, max_hp: u16 };
    const MockEnemy = struct { max_hp: u16 };
    const MockParty = struct {
        members: [2]MockMember,
        pub fn at(self: *@This(), idx: usize) *MockMember {
            return &self.members[idx];
        }
    };
    const MockState = struct {
        phase: enum { entering, battle_menu, command, resolving, victory, defeat, escaped } = .battle_menu,
        round: u32 = 1,
        enemy_hp: [6]u16 = .{ 9000, 0, 0, 0, 0, 0 },
        enemies: [4]MockEnemy = .{ .{ .max_hp = 9000 }, .{ .max_hp = 3800 }, .{ .max_hp = 3800 }, .{ .max_hp = 7500 } },
        enemy_len: usize = 1,
        progress: struct { party: MockParty } = .{ .party = .{ .members = .{ .{ .hp = 12, .max_hp = 200 }, .{ .hp = 5, .max_hp = 180 } } } },

        pub fn enemyCount(self: *const @This()) usize {
            return self.enemy_len;
        }
        pub fn enemy(self: *const @This(), idx: usize) MockEnemy {
            return self.enemies[idx];
        }
        pub fn partyCount(self: *const @This()) usize {
            return self.progress.party.members.len;
        }
    };
    const MockInput = struct { confirm: bool = false, cancel: bool = false };

    // 1. 3-Party Luca Blight wave relay restores party HP on wave 2 and wave 3.
    var luca_st: MockState = .{};
    var luca: Runner = .{};
    attachS2BossScript(&luca, "vg01_0", "Luca Blight");
    try std.testing.expect(luca.tick(&luca_st, MockInput{}));
    try std.testing.expectEqual(@as(u8, 1), luca.boss_wave);
    _ = luca.tick(&luca_st, MockInput{ .confirm = true });
    luca_st.enemy_hp[0] = 5800; // <= 66% -> Wave 2 (Viktor's Squad)
    try std.testing.expect(luca.tick(&luca_st, MockInput{}));
    try std.testing.expectEqual(@as(u8, 2), luca.boss_wave);
    try std.testing.expectEqual(@as(u16, 200), luca_st.progress.party.members[0].hp);
    _ = luca.tick(&luca_st, MockInput{ .confirm = true });
    luca_st.enemy_hp[0] = 2800; // <= 33% -> Wave 3 (Riou's Squad)
    try std.testing.expect(luca.tick(&luca_st, MockInput{}));
    try std.testing.expectEqual(@as(u8, 3), luca.boss_wave);

    // 2. 4-Part Beast Rune keeps Core (slot 3) shielded until Head & Legs fall.
    var beast_st: MockState = .{
        .enemy_len = 4,
        .enemy_hp = .{ 5500, 3800, 3800, 7500, 0, 0 },
        .enemies = .{ .{ .max_hp = 5500 }, .{ .max_hp = 3800 }, .{ .max_hp = 3800 }, .{ .max_hp = 7500 } },
    };
    var beast: Runner = .{};
    attachS2BossScript(&beast, "vc20_0", "Beast Head");
    try std.testing.expect(beast.tick(&beast_st, MockInput{}));
    try std.testing.expect(beast.enemy_invincible[3]);
    _ = beast.tick(&beast_st, MockInput{ .confirm = true });
    beast_st.enemy_hp[3] = 0;
    _ = beast.tick(&beast_st, MockInput{});
    try std.testing.expectEqual(@as(u16, 1), beast_st.enemy_hp[3]); // Core stays protected!
    // Defeat Head + Right Leg + Left Leg -> Core unlocks!
    beast_st.enemy_hp[0] = 0;
    beast_st.enemy_hp[1] = 0;
    beast_st.enemy_hp[2] = 0;
    try std.testing.expect(beast.tick(&beast_st, MockInput{}));
    try std.testing.expect(!beast.enemy_invincible[3]);

    // 3. Ordinary rooms inside VG/VI/VA01 prefixes must NOT match Luca/Neclord/Rowd boss scripts.
    var non_boss: Runner = .{};
    attachS2BossScript(&non_boss, "vg02_0", "Highland Soldier");
    try std.testing.expect(non_boss.tick(&luca_st, MockInput{}));
    try std.testing.expectEqualStrings("Highland Soldier", non_boss.active_dialogue.?.speaker);
    attachS2BossScript(&non_boss, "vi03_0", "Zombie");
    try std.testing.expect(non_boss.tick(&luca_st, MockInput{}));
    try std.testing.expectEqualStrings("Zombie", non_boss.active_dialogue.?.speaker);
    attachS2BossScript(&non_boss, "va01_tent_2", "Scout");
    try std.testing.expect(non_boss.tick(&luca_st, MockInput{}));
    try std.testing.expectEqualStrings("Scout", non_boss.active_dialogue.?.speaker);
}
