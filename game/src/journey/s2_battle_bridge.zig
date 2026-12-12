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
const journey = @import("journey.zig");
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

pub fn begin(
    state: *journey.State,
    vm: *s2_event_runtime.State,
    request: *s2_event_runtime.PendingBattle,
) !bool {
    if (state.mode != .field or state.s2_active_battle != null) return false;
    if (state.combat.content.enemies.len == 0 or state.combat.content.encounters.len == 0) {
        vm.pending_battle = null;
        return false;
    }

    // Ensure any mid-tile field movement settles cleanly before entering combat.
    state.field_state.walking = false;
    state.field_state.remaining = 0;
    state.field_state.action_pending = false;
    state.field_state.rest_ticks = 0;
    state.field_state.dialogue = null;

    const site = request.site;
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
                        .sprite = template.sprite,
                        .attack = template.attack,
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

    state.s2_active_battle = active;
    errdefer state.restoreS2BattleContent();

    if (built_from_catalog) {
        const stored = &state.s2_active_battle.?;
        const count = stored.enemy_count;
        var exp_total: u16 = 0;
        for (stored.enemies[0..count]) |e| exp_total +|= @as(u16, e.level) * 20;
        stored.encounter_buf[0] = .{
            .id = "s2_live_battle",
            .title = "Battle",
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
    return true;
}
