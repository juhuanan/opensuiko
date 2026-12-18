//! Headless Combat, Duel, and War Playground sandbox controller for `suikoden-manager`.
const std = @import("std");
const battle = @import("battle");
const duel = @import("duel");
const journey = @import("journey");
const journey_boot = @import("journey_boot");
const journey_content = @import("journey_content");
const pause = @import("pause_menu");
const s2_event_runtime = @import("s2_event_runtime");
const war = @import("war");
const war_scenarios_data = @import("war_scenarios_data");
const war_session = @import("war_session");

pub const SandboxMode = enum(usize) {
    party_battle = 0,
    duel = 1,
    war = 2,

    pub fn label(self: SandboxMode) []const u8 {
        return switch (self) {
            .party_battle => "Party Battle",
            .duel => "1v1 Duel",
            .war => "Major War",
        };
    }
};

pub const BattleEntry = struct {
    label: []const u8,
    kind: union(enum) {
        baseline_encounter: usize,
        s2_ordinary: struct { area_idx: usize, enc_idx: usize, selector: u16 },
    },
};

pub const DuelEntry = struct {
    label: []const u8,
    kind: union(enum) {
        s1: []const u8,
        s2_program: u8,
        s2_practice,
    },
};

pub const WarEntry = struct {
    label: []const u8,
    kind: union(enum) {
        s1: []const u8,
        s2_selector: u8,
    },
};

pub const Playground = struct {
    gpa: std.mem.Allocator,
    io: std.Io,
    boot: journey_boot.Boot,
    state: *journey.State,
    arena: std.heap.ArenaAllocator,
    battles: []BattleEntry = &.{},
    duels: []DuelEntry = &.{},
    wars: []WarEntry = &.{},
    active_mode: SandboxMode = .party_battle,
    selected_index: usize = 0,
    seed: u32 = 12345,
    paused: bool = false,
    speed_idx: usize = 2, // 1.0x
    reveal_duel_tell: bool = false,
    last_error: []const u8 = "",
    s1_duel_parsed: ?duel.ParsedContent = null,
    s1_war_parsed: ?war.ParsedPacket = null,

    pub fn init(init_ctx: std.process.Init, pkg_dir: []const u8) !*Playground {
        var diag: journey_content.Diagnostic = .{};
        const self = try init_ctx.gpa.create(Playground);
        errdefer init_ctx.gpa.destroy(self);

        self.* = .{
            .gpa = init_ctx.gpa,
            .io = init_ctx.io,
            .boot = try journey_boot.loadDirectory(init_ctx, pkg_dir, false, &diag),
            .state = undefined,
            .arena = std.heap.ArenaAllocator.init(init_ctx.gpa),
        };
        errdefer {
            self.arena.deinit();
            self.boot.deinit();
        }
        self.state = &self.boot.state;
        self.state.bind();
        self.state.s2_live_battles = true;
        try self.buildScenarioLists(self.arena.allocator());
        return self;
    }

    pub fn deinit(self: *Playground) void {
        const gpa = self.gpa;
        self.state.deinitActiveModes();
        if (self.s1_duel_parsed) |p| p.deinit();
        if (self.s1_war_parsed) |p| p.deinit();
        self.arena.deinit();
        self.boot.deinit();
        gpa.destroy(self);
    }

    fn buildScenarioLists(self: *Playground, alloc: std.mem.Allocator) !void {
        // 1. Party Battles
        var b_list: std.ArrayList(BattleEntry) = .empty;
        for (self.boot.bundle.combat.encounters, 0..) |enc, i| {
            const lbl = try std.fmt.allocPrint(alloc, "[Trial] {s} ({d} foes)", .{ if (enc.title.len > 0) enc.title else enc.id, enc.enemies.len });
            try b_list.append(alloc, .{ .label = lbl, .kind = .{ .baseline_encounter = i } });
        }
        if (self.boot.bundle.combat.s2_ordinary_formations) |cat| {
            for (cat.areas, 0..) |area, ai| {
                for (area.encounters, 0..) |enc, ei| {
                    var foe_name: []const u8 = "Formation";
                    for (enc.variants[0].slots) |maybe_slot| {
                        if (maybe_slot) |slot| {
                            if (slot.profile < area.enemies.len and area.enemies[slot.profile].name.len > 0) {
                                foe_name = area.enemies[slot.profile].name;
                                break;
                            }
                        }
                    }
                    const lbl = try std.fmt.allocPrint(alloc, "[R{d:0>2}-A{d:0>2}] #{d} {s}", .{ area.region, area.area, enc.selector, foe_name });
                    try b_list.append(alloc, .{ .label = lbl, .kind = .{ .s2_ordinary = .{ .area_idx = ai, .enc_idx = ei, .selector = enc.selector } } });
                }
            }
        }
        self.battles = try b_list.toOwnedSlice(alloc);

        // 2. Duels (S2 + S1)
        var d_list: std.ArrayList(DuelEntry) = .empty;
        if (self.boot.bundle.data.isSuikoden2()) {
            if (self.boot.bundle.s2_duel_programs) |pkt| {
                for (pkt.programs, 0..) |entry, idx| {
                    var name_buf: [64]u8 = undefined;
                    var opp_name: []const u8 = "Challenger";
                    if (self.state.s2_vm) |*vm| {
                        if (vm.currentName(entry.rules.material.opponent.native_id)) |sample| {
                            const slice = sample.text.slice();
                            if (slice.len > 0) {
                                const take = @min(slice.len, name_buf.len);
                                @memcpy(name_buf[0..take], slice[0..take]);
                                opp_name = name_buf[0..take];
                            }
                        }
                    }
                    const lbl = try std.fmt.allocPrint(alloc, "[S2 #{d}] vs {s} (HP {d})", .{ idx, opp_name, entry.rules.material.opponent.initial_hp });
                    try d_list.append(alloc, .{ .label = lbl, .kind = .{ .s2_program = @intCast(idx) } });
                }
            }
            try d_list.append(alloc, .{ .label = "[S2 Practice] Riou vs Challenger", .kind = .s2_practice });
        }
        if (duel.load(self.gpa, duel.content_zon)) |parsed| {
            self.s1_duel_parsed = parsed;
            for (parsed.value.duels) |entry| {
                const f0 = entry.fighters[0].name;
                const f1 = entry.fighters[1].name;
                const lbl = try std.fmt.allocPrint(alloc, "[S1] {s} vs {s}", .{ f0, f1 });
                try d_list.append(alloc, .{ .label = lbl, .kind = .{ .s1 = try alloc.dupe(u8, entry.id) } });
            }
        } else |_| {}
        self.duels = try d_list.toOwnedSlice(alloc);

        // 3. Wars (S2 + S1)
        var w_list: std.ArrayList(WarEntry) = .empty;
        if (self.boot.bundle.data.isSuikoden2()) {
            if (self.boot.bundle.s2_war_plans) |pkt| {
                for (pkt.scenarios, 0..) |sc, i| {
                    const lbl = try std.fmt.allocPrint(alloc, "[S2 War #{d}] {s}", .{ sc.selector, if (i == 0) "Skirmish" else "Tactical Battle" });
                    try w_list.append(alloc, .{ .label = lbl, .kind = .{ .s2_selector = sc.selector } });
                }
            } else {
                try w_list.append(alloc, .{ .label = "[S2 War #0] Tactical Skirmish", .kind = .{ .s2_selector = 0 } });
            }
        }
        if (war.load(self.gpa, war_scenarios_data.zon)) |parsed| {
            self.s1_war_parsed = parsed;
            for (parsed.value.scenarios) |sc| {
                const lbl = try std.fmt.allocPrint(alloc, "[S1 War #{d}] {s}", .{ sc.selector, sc.id });
                try w_list.append(alloc, .{ .label = lbl, .kind = .{ .s1 = try alloc.dupe(u8, sc.id) } });
            }
        } else |_| {}
        self.wars = try w_list.toOwnedSlice(alloc);
    }

    pub fn scenarioCount(self: *const Playground, mode: SandboxMode) usize {
        return switch (mode) {
            .party_battle => self.battles.len,
            .duel => self.duels.len,
            .war => self.wars.len,
        };
    }

    pub fn scenarioLabel(self: *const Playground, mode: SandboxMode, idx: usize) []const u8 {
        return switch (mode) {
            .party_battle => self.battles[idx].label,
            .duel => self.duels[idx].label,
            .war => self.wars[idx].label,
        };
    }

    pub fn resetStateForLaunch(self: *Playground) !void {
        self.state.deinitActiveModes();
        self.boot.state = try self.boot.newState();
        self.state = &self.boot.state;
        self.state.bind();
        self.state.s2_live_battles = true;
        self.state.elapsed_ticks = @max(@as(u32, 1), self.seed);
        self.state.combat.seed = self.seed;
        self.state.combat.random = .init(self.seed);
        self.last_error = "";
    }

    pub fn launchSelected(self: *Playground) !void {
        try self.resetStateForLaunch();
        const count = self.scenarioCount(self.active_mode);
        if (count == 0 or self.selected_index >= count) {
            self.last_error = "No scenarios available in this category.";
            return error.NoScenarioAvailable;
        }
        switch (self.active_mode) {
            .party_battle => switch (self.battles[self.selected_index].kind) {
                .baseline_encounter => |enc_idx| {
                    self.state.combat.encounter = enc_idx % @max(@as(usize, 1), self.state.combat.content.encounters.len);
                    self.state.combat.startEncounter();
                    self.state.combat.phase = .battle_menu;
                    self.state.mode = .battle;
                },
                .s2_ordinary => |ord| {
                    const cat = self.boot.bundle.combat.s2_ordinary_formations orelse return error.MissingS2Formations;
                    const area = cat.areas[ord.area_idx];
                    if (self.state.s2_vm) |*vm| {
                        var req: s2_event_runtime.PendingBattle = .{ .site = .{
                            .visit = 1,
                            .region = area.region,
                            .area = area.area,
                            .scene = 0,
                            .event = 0,
                            .pc = 0,
                            .mode = 1,
                            .selector = @truncate(ord.selector),
                        } };
                        if (!try self.state.startS2BattleBridge(vm, &req)) {
                            self.state.combat.startEncounter();
                            self.state.combat.phase = .battle_menu;
                            self.state.mode = .battle;
                        }
                    } else {
                        self.state.combat.startEncounter();
                        self.state.combat.phase = .battle_menu;
                        self.state.mode = .battle;
                    }
                },
            },
            .duel => switch (self.duels[self.selected_index].kind) {
                .s1 => |duel_id| try self.state.startDuelById(self.gpa, duel_id),
                .s2_practice => try self.state.startS2Duel(
                    null,
                    .{ "Riou", "Challenger" },
                    .{
                        .{ .maximum_hp = 280, .hp = 280, .attack = 165, .defense = 95 },
                        .{ .maximum_hp = 240, .hp = 240, .attack = 150, .defense = 80 },
                    },
                    .{ .bios_state = @max(@as(u32, 1), self.seed) },
                ),
                .s2_program => |selector| {
                    if (self.state.s2_vm) |*vm| {
                        var req: s2_event_runtime.PendingBattle = .{ .site = .{
                            .visit = 1,
                            .region = 0,
                            .area = 0,
                            .scene = 0,
                            .event = 0,
                            .pc = 0,
                            .mode = 2,
                            .selector = selector,
                        } };
                        _ = try self.state.startS2BattleBridge(vm, &req);
                    }
                },
            },
            .war => switch (self.wars[self.selected_index].kind) {
                .s1 => |sc_id| try self.state.startWarById(self.gpa, sc_id, @max(@as(u32, 1), self.seed)),
                .s2_selector => |selector| {
                    if (self.state.s2_vm) |*vm| {
                        var req: s2_event_runtime.PendingBattle = .{ .site = .{
                            .visit = 1,
                            .region = 0,
                            .area = 0,
                            .scene = 0,
                            .event = 0,
                            .pc = 0,
                            .mode = 0,
                            .selector = selector,
                            .war_return = .{ .region = 0, .area = 0, .scene = 0, .hx = 10, .hy = 10 },
                        } };
                        _ = try self.state.startS2BattleBridge(vm, &req);
                    }
                },
            },
        }
        self.state.bind();
    }

    pub fn tickStep(self: *Playground, count: usize, menu_in: pause.Input, combat_in: battle.Input) !void {
        for (0..count) |_| {
            if (self.state.mode == .field or self.state.mode == .game_over) break;
            _ = try self.state.advanceSimulation(.{ .menu = menu_in, .combat = combat_in });
        }
    }

    pub fn adjustPartyLevel(self: *Playground, delta: i32) void {
        const count = self.state.combat.partyCount();
        for (0..count) |i| {
            const ch = self.state.combat.characterMut(i);
            const cur: i32 = ch.level;
            const next: u8 = @intCast(std.math.clamp(cur + delta, 1, 99));
            ch.level = next;
            const m = self.state.combat.progress.party.at(i);
            const bonus: u16 = @as(u16, next) * 14;
            m.max_hp = @max(@as(u16, 40), bonus);
            m.hp = m.max_hp;
        }
    }

    pub fn healParty(self: *Playground) void {
        const count = self.state.combat.partyCount();
        for (0..count) |i| {
            const m = self.state.combat.progress.party.at(i);
            m.hp = m.max_hp;
            m.status = .healthy;
        }
    }

    pub fn refillMp(self: *Playground) void {
        const count = self.state.combat.partyCount();
        for (0..count) |i| {
            self.state.combat.refillMagic(i);
        }
    }

    pub fn setEnemiesOneHp(self: *Playground) void {
        const ec = self.state.combat.enemyCount();
        for (0..ec) |i| {
            if (self.state.combat.enemy_hp[i] > 1) self.state.combat.enemy_hp[i] = 1;
        }
    }

    pub fn duelCommand(self: *Playground, cmd: duel.Command) !void {
        if (self.state.mode == .duel) {
            if (self.state.active_duel) |*ad| {
                if (ad.state.phase == .choosing) try ad.state.choose(cmd);
            }
        }
    }

    pub fn warCommand(self: *Playground, index: usize) void {
        if (self.state.mode != .war) return;
        if (self.state.s2_active_war) |*s2w| {
            s2w.command_index = @intCast(@min(index, 3));
            s2w.update(.{ .confirm = true });
        } else if (self.state.active_war) |*aw| {
            aw.session.command_index = @intCast(@min(index, 3));
            aw.session.update(.{ .confirm = true }) catch {};
        }
    }
};

test "Playground initializes cleanly and launches Battle, Duel, and War on s2-opening" {
    const candidates = [_][]const u8{
        "kit/work/scratch/s2-opening",
        "../kit/work/scratch/s2-opening",
        "../../scratch/s2-opening",
        "../../../scratch/s2-opening",
    };
    const io = std.testing.io;
    const abs_pack: [:0]u8 = for (candidates) |cand| {
        if (std.Io.Dir.cwd().realPathFileAlloc(io, cand, std.testing.allocator)) |real| {
            if (std.Io.Dir.cwd().openDir(io, real, .{})) |d| {
                var dir = d;
                dir.close(io);
                break real;
            } else |_| std.testing.allocator.free(real);
        } else |_| {}
    } else return;
    defer std.testing.allocator.free(abs_pack);

    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    var map = std.process.Environ.Map.init(std.testing.allocator);
    defer map.deinit();

    const init: std.process.Init = .{
        .minimal = .{ .environ = std.testing.environ, .args = std.mem.zeroes(std.process.Args) },
        .arena = &arena,
        .gpa = std.testing.allocator,
        .io = io,
        .environ_map = &map,
        .preopens = .empty,
    };

    var pg = try Playground.init(init, abs_pack);
    defer pg.deinit();

    try std.testing.expect(pg.scenarioCount(.party_battle) >= 1);
    try std.testing.expect(pg.scenarioCount(.duel) >= 1);
    try std.testing.expect(pg.scenarioCount(.war) >= 1);

    // 1. Launch Party Battle + cheats
    pg.active_mode = .party_battle;
    pg.selected_index = 0;
    try pg.launchSelected();
    try std.testing.expectEqual(journey.Mode.battle, pg.state.mode);
    pg.adjustPartyLevel(5);
    pg.healParty();
    pg.setEnemiesOneHp();
    try std.testing.expectEqual(@as(u16, 1), pg.state.combat.enemy_hp[0]);
    try pg.tickStep(4, .{}, .{});

    // 2. Launch 1v1 Duel + AI inspect + command
    pg.active_mode = .duel;
    pg.selected_index = 0;
    try pg.launchSelected();
    try std.testing.expectEqual(journey.Mode.duel, pg.state.mode);
    try std.testing.expect(pg.state.active_duel != null);
    try pg.duelCommand(.attack);
    try pg.tickStep(6, .{}, .{});

    // 3. Launch War + step
    pg.active_mode = .war;
    pg.selected_index = 0;
    try pg.launchSelected();
    try std.testing.expectEqual(journey.Mode.war, pg.state.mode);
    pg.warCommand(0);
    try pg.tickStep(4, .{}, .{});
}
