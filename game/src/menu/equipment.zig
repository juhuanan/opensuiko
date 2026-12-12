//! Equipment slots, character status/strength inspection, and shared character notices.
const field = @import("field");
const pause = @import("../pause_menu.zig");
const nav = @import("navigation.zig");

pub fn handle(state: *pause.State, game: *field.State, input: pause.Input) pause.Effect {
    switch (state.phase) {
        .equipment => {
            nav.cycleLeftRight(&state.member, game.progress.party.len, input.left, input.right);
            var slot_index: usize = @backingInt(state.equipment_slot);
            nav.cycleUpDown(&slot_index, 5, input.field.menu_direction);
            state.equipment_slot = @fromBackingInt(@intCast(slot_index));
            if (input.field.action) {
                state.phase = .equipment_items;
                state.slot = 0;
            }
        },
        .equipment_items => {
            const combat = state.combat.?;
            if (state.is_s2) {
                const choices: usize = @as(usize, state.s2_bag_len) + 1;
                state.slot = @min(state.slot, choices - 1);
                nav.cycleUpDown(&state.slot, choices, input.field.menu_direction);
                if (input.field.action) {
                    const rules = combat.content.systems orelse {
                        state.message = "Equipment rules unavailable.";
                        state.character_page = .equipment;
                        state.phase = .character_notice;
                        return .none;
                    };
                    const previous = combat.characterAt(state.member).loadout.get(state.equipment_slot);
                    if (state.slot == 0) {
                        if (previous) |prev_id| {
                            if (state.s2_bag_len >= state.s2_bag_buf.len) {
                                state.message = "Your bag is full.";
                            } else {
                                combat.equipSlot(state.member, state.equipment_slot, null) catch {
                                    state.message = "Could not remove equipment.";
                                    state.character_page = .equipment;
                                    state.phase = .character_notice;
                                    return .none;
                                };
                                const eq = rules.equipment[prev_id];
                                _ = state.s2BagPush(.{
                                    .category = 1,
                                    .index = pause.State.s2ParseId("s2_bogu_", eq.id) orelse 0,
                                    .name = eq.name,
                                    .price = 0,
                                });
                                state.message = "Equipment changed.";
                            }
                        } else state.message = "Nothing equipped in that slot.";
                        state.character_page = .equipment;
                        state.phase = .character_notice;
                        return .none;
                    }
                    const offer = state.s2_bag_buf[state.slot - 1];
                    const item = pause.State.s2EquipmentIndex(combat, offer) orelse {
                        state.message = "This is not wearable equipment.";
                        state.character_page = .equipment_items;
                        state.phase = .character_notice;
                        return .none;
                    };
                    combat.checkEquipment(state.member, state.equipment_slot, item) catch {
                        state.message = "This member cannot equip that item here.";
                        state.character_page = .equipment;
                        state.phase = .character_notice;
                        return .none;
                    };
                    combat.equipSlot(state.member, state.equipment_slot, item) catch {
                        state.message = "This member cannot equip that item here.";
                        state.character_page = .equipment;
                        state.phase = .character_notice;
                        return .none;
                    };
                    _ = state.s2BagRemove(state.slot - 1);
                    if (previous) |prev_id| {
                        const eq = rules.equipment[prev_id];
                        _ = state.s2BagPush(.{
                            .category = 1,
                            .index = pause.State.s2ParseId("s2_bogu_", eq.id) orelse 0,
                            .name = eq.name,
                            .price = 0,
                        });
                    }
                    state.message = "Equipment changed.";
                    state.character_page = .equipment;
                    state.phase = .character_notice;
                }
                return .none;
            }
            const choices = game.progress.party.at(state.member).inventory.count() + 1;
            nav.cycleUpDown(&state.slot, choices, input.field.menu_direction);
            if (input.field.action) {
                const item = if (state.slot == 0) null else combat.gearIndex(game.progress.party.at(state.member).inventory.slots[state.slot - 1].?.id) orelse {
                    state.message = "This is not wearable equipment.";
                    state.character_page = .equipment_items;
                    state.phase = .character_notice;
                    return .none;
                };
                state.message = "Equipment changed.";
                if (input.party_transactions) {
                    state.character_page = .equipment;
                    state.phase = .character_notice;
                    return .party_equip;
                }
                combat.equipSlotOwned(state.member, state.equipment_slot, item) catch |err| {
                    state.message = if (err == error.ItemUnavailable) "You do not own a spare of this item." else "This member cannot equip that item here.";
                };
                state.character_page = .equipment;
                state.phase = .character_notice;
            }
        },
        .strength => {
            if (input.field.menu_direction != null) state.strength_details = !state.strength_details;
            nav.cycleLeftRight(&state.member, game.progress.party.len, input.left, input.right);
            if (input.field.action) state.phase = .root;
        },
        .character_notice => if (input.field.action) {
            state.phase = state.character_page;
        },
        else => unreachable,
    }
    return .none;
}
