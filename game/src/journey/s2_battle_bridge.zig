//! Live bridge connecting compiled Suikoden II Event VM battle triggers
//! (`s2_event_runtime.PendingBattle`) to the shared `battle.State` combat loop.
//!
//! Uses disc-derived `s2_ordinary_formations` enemy stats, levels, potch
//! rewards, and formation rows when present in `combat.content`, falling back
//! safely to the bundle's baseline encounter so gameplay never stalls on an
//! unresolved selector, and cleanly restoring `combat.content` + clearing
//! `s2_vm.pending_battle` when battle completes.
const std = @import("std");
const battle = @import("battle");
const battle_flow = @import("journey_battle");
const duel = @import("duel");
const war = @import("war");
const journey = @import("journey.zig");
const modes = @import("modes.zig");
const s2_event_runtime = @import("s2_event_runtime");

const foe_ids = [6][]const u8{
    "s2_foe_0",
    "s2_foe_1",
    "s2_foe_2",
    "s2_foe_3",
    "s2_foe_4",
    "s2_foe_5",
};

const default_positions = [6]battle.Position{
    .{ .x = -120, .y = 0, .z = -35 },
    .{ .x = -120, .y = 0, .z = 0 },
    .{ .x = -120, .y = 0, .z = 35 },
    .{ .x = -155, .y = 0, .z = -35 },
    .{ .x = -155, .y = 0, .z = 0 },
    .{ .x = -155, .y = 0, .z = 35 },
};

fn resolveEnemyVisualProfile(saved_enemies: []const battle.Profile, src: anytype, fallback: battle.Profile) battle.Profile {
    if (src.programs) |progs| {
        if (progs.material) |mat| {
            var id_buf: [24]u8 = undefined;
            if (std.fmt.bufPrint(&id_buf, "s2_mat_{s}", .{std.fmt.bytesToHex(mat.word_hash[0..8], .lower)})) |mat_id| {
                for (saved_enemies) |candidate| {
                    if (std.mem.eql(u8, candidate.id, mat_id)) return candidate;
                }
            } else |_| {}
        }
    }
    return fallback;
}

const S2BossTemplate = struct {
    name: []const u8,
    max_hp: u16,
    level: u8,
    atk: u16,
    def: u16,
    mag: u16,
    spd: u16,
    potch: u32,
    row: battle.Row,
};

fn isExactBossRoom(room_id: []const u8, candidates: []const []const u8) bool {
    for (candidates) |cand| {
        if (std.mem.eql(u8, room_id, cand)) return true;
    }
    return false;
}

fn buildS2BossFormation(
    active: *journey.S2ActiveBattle,
    room_id: []const u8,
    template: battle.Profile,
    commander_template: battle.Profile,
) bool {
    const specs: []const S2BossTemplate = if (isExactBossRoom(room_id, &.{ "vc20_0", "vc20_1", "vc20_room_0" })) &.{
        .{ .name = "Beast Head", .max_hp = 5500, .level = 60, .atk = 210, .def = 135, .mag = 160, .spd = 130, .potch = 5000, .row = .front },
        .{ .name = "Right Leg", .max_hp = 3800, .level = 58, .atk = 185, .def = 120, .mag = 110, .spd = 115, .potch = 2500, .row = .front },
        .{ .name = "Left Leg", .max_hp = 3800, .level = 58, .atk = 185, .def = 120, .mag = 110, .spd = 115, .potch = 2500, .row = .front },
        .{ .name = "Beast Core", .max_hp = 7500, .level = 62, .atk = 230, .def = 150, .mag = 195, .spd = 140, .potch = 10000, .row = .back },
    } else if (isExactBossRoom(room_id, &.{ "vg01_0", "vg05_0", "vg01_room_0" })) &.{
        .{ .name = "Luca Blight", .max_hp = 9000, .level = 54, .atk = 225, .def = 140, .mag = 110, .spd = 145, .potch = 15000, .row = .front },
    } else if (isExactBossRoom(room_id, &.{ "vi05_0", "vi06_0", "vi05_room_0" })) &.{
        .{ .name = "Neclord", .max_hp = 6500, .level = 46, .atk = 180, .def = 125, .mag = 165, .spd = 130, .potch = 8000, .row = .front },
    } else if (isExactBossRoom(room_id, &.{ "vc19_0", "vc19_1", "vc19_room_0" })) &.{
        .{ .name = "Culgan", .max_hp = 4200, .level = 56, .atk = 195, .def = 130, .mag = 130, .spd = 145, .potch = 6000, .row = .front },
        .{ .name = "Seed", .max_hp = 4200, .level = 56, .atk = 205, .def = 125, .mag = 115, .spd = 140, .potch = 6000, .row = .front },
    } else if (isExactBossRoom(room_id, &.{ "va01_0", "va01_room_0" })) &.{
        .{ .name = "Captain Rowd", .max_hp = 260, .level = 8, .atk = 44, .def = 24, .mag = 14, .spd = 32, .potch = 300, .row = .back },
        .{ .name = "Highland Soldier", .max_hp = 65, .level = 4, .atk = 24, .def = 14, .mag = 8, .spd = 20, .potch = 80, .row = .front },
        .{ .name = "Highland Soldier", .max_hp = 65, .level = 4, .atk = 24, .def = 14, .mag = 8, .spd = 20, .potch = 80, .row = .front },
    } else return false;

    var count: usize = 0;
    for (specs, 0..) |sp, i| {
        if (count >= 6) break;
        const vis = if (i == 0) commander_template else template;
        active.enemy_ids[count] = foe_ids[count];
        active.enemy_positions[count] = default_positions[if (sp.row == .front) count % 3 else 3 + (count % 3)];
        active.enemy_rows[count] = sp.row;
        active.enemies[count] = .{
            .id = foe_ids[count],
            .name = sp.name,
            .max_hp = sp.max_hp,
            .level = sp.level,
            .stats = .{
                .attack = sp.atk,
                .magic = sp.mag,
                .skill = @max(@as(u16, 20), sp.atk / 2),
                .defense = sp.def,
                .magic_defense = sp.def,
                .speed = sp.spd,
                .luck = 20,
            },
            .sprite = vis.sprite,
            .attack = vis.attack,
            .motion = template.motion,
            .money = sp.potch,
        };
        count += 1;
    }
    if (count == 0) return false;
    active.enemy_count = count;
    active.fallback_only = false;
    return true;
}

pub fn begin(
    state: *journey.State,
    vm: *s2_event_runtime.State,
    request: *s2_event_runtime.PendingBattle,
) !bool {
    if (state.mode != .field or state.s2_active_battle != null or state.active_duel != null or state.active_war != null or state.s2_active_war != null) return false;

    // Ensure any mid-tile field movement settles cleanly before entering combat.
    state.field_state.walking = false;
    state.field_state.remaining = 0;
    state.field_state.action_pending = false;
    state.field_state.rest_ticks = 0;
    state.field_state.dialogue = null;

    const site = request.site;
    if (site.mode == 2) {
        try beginDuel(state, vm, site.selector);
        return true;
    }
    if (site.war_return != null) {
        try beginWar(state, vm, site.selector);
        return true;
    }

    if (state.combat.content.enemies.len == 0 or state.combat.content.encounters.len == 0) {
        vm.pending_battle = null;
        return false;
    }

    const saved_enemies = state.combat.content.enemies;
    const saved_encounters = state.combat.content.encounters;
    const template = saved_enemies[0];

    var active: journey.S2ActiveBattle = .{
        .site = site,
        .fallback_only = true,
        .saved_enemies = saved_enemies,
        .saved_encounters = saved_encounters,
    };

    var built_from_catalog = false;
    if (site.ordinary()) {
        if (state.combat.content.s2_ordinary_formations) |catalog| {
            if (catalog.findDiagnostic(site.region, site.area, site.selector)) |bound| {
                const area = bound.area;
                const ordinal = bound.encounter.ordinalForDraw(state.combat.roll()) catch 1;
                const variant = bound.encounter.at(ordinal) catch &bound.encounter.variants[0];

                var count: usize = 0;
                for (variant.slots, 0..) |maybe_slot, slot_idx| {
                    const slot = maybe_slot orelse continue;
                    if (slot.profile >= area.enemies.len or count >= 6) continue;
                    const src = area.enemies[slot.profile];

                    const visual = resolveEnemyVisualProfile(saved_enemies, src, template);
                    active.enemy_ids[count] = foe_ids[count];
                    active.enemy_positions[count] = default_positions[slot_idx];
                    active.enemy_rows[count] = if (slot_idx < 3) .front else .back;
                    active.enemies[count] = .{
                        .id = foe_ids[count],
                        .name = if (src.name.len > 0) src.name else template.name,
                        .max_hp = @max(@as(u16, 1), src.max_hp),
                        .level = @max(@as(u8, 1), src.level),
                        .stats = .{
                            .attack = @max(@as(u16, 1), src.stats[0]),
                            .magic = src.stats[1],
                            .skill = @max(@as(u16, 1), src.stats[2]),
                            .defense = src.stats[3],
                            .magic_defense = src.stats[4],
                            .speed = @max(@as(u16, 1), src.stats[5]),
                            .luck = src.stats[6],
                        },
                        .sprite = visual.sprite,
                        .attack = visual.attack,
                        .motion = template.motion,
                        .money = @as(u32, src.base_potch) * @as(u32, src.potch_multiplier),
                    };
                    count += 1;
                }
                if (count > 0) {
                    active.fallback_only = false;
                    active.enemy_count = count;
                    built_from_catalog = true;
                }
            }
        }
    }

    if (!built_from_catalog and site.mode == 1) {
        const room_id = state.package.rooms[state.field_state.room].id;
        const cmd_tmpl = if (saved_enemies.len > 1) saved_enemies[1] else template;
        if (buildS2BossFormation(&active, room_id, template, cmd_tmpl)) {
            built_from_catalog = true;
        }
    }

    state.s2_active_battle = active;
    errdefer state.restoreS2BattleContent();

    if (built_from_catalog) {
        const stored = &state.s2_active_battle.?;
        const count = stored.enemy_count;
        var exp_total: u16 = 0;
        var all_same = true;
        const first_name = stored.enemies[0].name;
        for (stored.enemies[0..count]) |e| {
            exp_total +|= @as(u16, e.level) * 20;
            if (!std.mem.eql(u8, e.name, first_name)) all_same = false;
        }
        const title_slice = if (count == 1)
            std.fmt.bufPrint(&stored.title_buf, "{s}", .{first_name}) catch "Battle"
        else if (all_same)
            std.fmt.bufPrint(&stored.title_buf, "{s} x{d}", .{ first_name, count }) catch "Battle"
        else
            std.fmt.bufPrint(&stored.title_buf, "{s} & Allies", .{first_name}) catch "Battle";
        stored.title_len = @intCast(title_slice.len);
        stored.encounter_buf[0] = .{
            .id = "s2_live_battle",
            .title = stored.titleSlice(),
            .enemies = stored.enemy_ids[0..count],
            .experience_per_member = @max(@as(u16, 20), exp_total),
            .positions = stored.enemy_positions[0..count],
            .enemy_rows = stored.enemy_rows[0..count],
            .escape_allowed = true,
        };
        state.combat.content.enemies = stored.enemies[0..count];
        state.combat.content.encounters = stored.encounter_buf[0..1];
    } else {
        // Non-ordinary or missing selector fallback: launch a baseline encounter cleanly.
        state.s2_active_battle.?.fallback_only = true;
    }

    try battle_flow.beginCombat(state, 0);
    state.combat.script.clear();
    if (site.mode == 1) {
        // Scripted boss / story battle: attach authentic S2 boss script rules.
        state.combat.escape_allowed = false;
        const boss_name = state.combat.content.enemies[0].name;
        const room_id = state.package.rooms[state.field_state.room].id;
        battle.script.attachS2BossScript(&state.combat.script, room_id, boss_name);
    }
    promoteBackRowIfFrontCleared(state);
    return true;
}

pub fn tickFieldEncounter(state: *journey.State, moved: bool) !bool {
    if (!moved or !state.s2_live_battles or state.mode != .field or state.menu.phase != .closed or state.field_state.dialogue != null) return false;
    if (state.s2_active_battle != null or state.active_duel != null or state.active_war != null or state.s2_active_war != null) return false;
    const vm = &(state.s2_vm orelse return false);
    if (vm.hasActiveModal() or vm.pending_battle != null) return false;
    const room = vm.current_room orelse return false;
    const catalog = state.combat.content.s2_ordinary_formations orelse return false;

    const threshold: u16 = if (room.encounter_gate) |gate| blk: {
        if (gate == 0) break :blk if (room.region == 12) @as(u16, 48) else return false;
        break :blk @max(@as(u16, 16), gate);
    } else if (room.region == 12) 48 else return false;

    var area_opt: ?*const @TypeOf(catalog.areas[0]) = null;
    for (catalog.areas) |*a| {
        if (a.region == room.region and a.area == room.area and a.encounters.len > 0) {
            area_opt = a;
            break;
        }
    }
    if (area_opt == null) {
        const search_region = if (room.region == 12) room.area else room.region;
        for (catalog.areas) |*a| {
            if (a.region == search_region and a.encounters.len > 0) {
                area_opt = a;
                break;
            }
        }
        if (area_opt == null) {
            for (catalog.areas) |*a| {
                if (a.encounters.len > 0) {
                    area_opt = a;
                    break;
                }
            }
        }
    }
    const area = area_opt orelse return false;

    state.s2_encounter_steps +|= 1;
    if (state.s2_encounter_steps < threshold) return false;
    state.s2_encounter_steps = 0;

    const enc = area.encounters[@as(usize, state.combat.roll()) % area.encounters.len];
    var req: s2_event_runtime.PendingBattle = .{ .site = .{
        .visit = vm.room_visit,
        .region = area.region,
        .area = area.area,
        .scene = room.scene_index,
        .event = 0,
        .pc = 0,
        .mode = 0,
        .selector = enc.selector,
    } };
    return try begin(state, vm, &req);
}

pub fn promoteBackRowIfFrontCleared(state: *journey.State) void {
    const stored = &(state.s2_active_battle orelse return);
    if (stored.fallback_only or stored.enemy_count == 0) return;
    for (0..stored.enemy_count) |i| {
        if (stored.enemy_rows[i] == .front and state.combat.enemy_hp[i] > 0) return;
    }
    for (0..stored.enemy_count) |i| {
        if (stored.enemy_rows[i] == .back and state.combat.enemy_hp[i] > 0) {
            stored.enemy_rows[i] = .front;
            stored.enemy_positions[i].x = -120;
        }
    }
}

const S2NameResolver = struct {
    vm: *const s2_event_runtime.State,
    buf: [32]u8 = @splat(0),

    pub fn resolve(self: *@This(), cid: u8) ?[]const u8 {
        const sample = self.vm.currentName(cid) orelse return null;
        const slice = sample.text.slice();
        if (slice.len == 0) return null;
        const n = @min(slice.len, self.buf.len);
        @memcpy(self.buf[0..n], slice[0..n]);
        return self.buf[0..n];
    }
};

fn beginDuel(state: *journey.State, vm: *const s2_event_runtime.State, selector: u8) !void {
    const items = state.combat.progress.party.items();
    var player_name: []const u8 = "Riou";
    const player: duel.FighterState = if (items.len > 0) blk: {
        const hero = items[0];
        if (hero.name.len > 0) player_name = hero.name;
        const stats = state.combat.stats(0);
        const max_hp: i32 = @max(@as(i32, hero.max_hp), 1);
        break :blk .{
            .maximum_hp = max_hp,
            .hp = std.math.clamp(@as(i32, hero.hp), 1, max_hp),
            .attack = @max(@as(u16, 1), stats.attack),
            .defense = stats.defense,
        };
    } else .{ .maximum_hp = 240, .hp = 240, .attack = 160, .defense = 80 };

    const seed: u32 = @max(@as(u32, 1), @as(u32, @truncate(state.elapsed_ticks +% 1)));
    var opp_buf: [32]u8 = @splat(0);
    var opp_name: []const u8 = "Opponent";
    var opp_fighter: duel.FighterState = .{ .maximum_hp = 240, .hp = 240, .attack = 140, .defense = 70 };
    var program: ?duel.s2.Program = null;

    if (state.s2_duel_programs) |packet| {
        if (packet.program(selector) orelse packet.program(0)) |entry| {
            program = entry.rules;
            const opp = entry.rules.material.opponent;
            const max_hp: i32 = @max(@as(i32, 1), @as(i32, opp.maximum_hp));
            opp_fighter = .{
                .maximum_hp = max_hp,
                .hp = std.math.clamp(@as(i32, opp.initial_hp), 1, max_hp),
                .attack = @max(@as(u16, 1), opp.native_stats[0]),
                .defense = opp.native_stats[3],
            };
            if (vm.currentName(opp.native_id)) |sample| {
                const slice = sample.text.slice();
                if (slice.len > 0) {
                    const n = @min(slice.len, opp_buf.len);
                    @memcpy(opp_buf[0..n], slice[0..n]);
                    opp_name = opp_buf[0..n];
                }
            }
        }
    }
    try modes.startS2Duel(state, program, .{ player_name, opp_name }, .{ player, opp_fighter }, .{ .bios_state = seed });
}

fn beginWar(state: *journey.State, vm: *const s2_event_runtime.State, selector: u8) !void {
    const seed: u32 = @max(@as(u32, 1), @as(u32, @truncate(state.elapsed_ticks +% 1)));
    if (state.s2_war_plans) |packet| {
        if (packet.scenario(selector) orelse packet.scenario(1)) |scenario| {
            var draws: [64]u15 = undefined;
            var r = seed;
            for (&draws) |*d| {
                r = r *% 1103515245 +% 12345;
                d.* = @intCast((r >> 16) & 0x7fff);
            }
            const default_assignments: war.s2.Assignments = @splat(0xff);
            const inputs: war.s2.Inputs = .{
                .status = if (vm.character_status) |*cs| &cs.flags else null,
                .assignments = &default_assignments,
                .story = &vm.story,
                .draws = &draws,
            };
            var resolver = S2NameResolver{ .vm = vm };
            const session = war.s2.Session.init(scenario, inputs, seed, &resolver);
            try modes.startS2War(state, session);
            return;
        }
    }
    try modes.startS2War(state, war.s2.Session.initFallback(selector, seed));
}
