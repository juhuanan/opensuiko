//! Rune master attach and detach service flow.
const field = @import("field");
const pause = @import("../../pause_menu.zig");
const nav = @import("../navigation.zig");
const runes = @import("../runes.zig");

pub fn handle(state: *pause.State, game: *field.State, input: pause.Input) void {
    switch (state.phase) {
        .rune_service => {
            nav.cycleLeftRight(&state.member, game.progress.party.len, input.left, input.right);
            nav.cycleUpDown(&state.service_action, 3, input.field.menu_direction);
            if (input.field.action) {
                state.target = state.member;
                state.yes = false;
                state.slot = 0;
                state.phase = switch (state.service_action) {
                    0 => .rune_attach,
                    1 => .confirm_rune_remove,
                    else => if (state.rune_from_menu) .rune else .closed,
                };
                if (state.phase == .rune) runes.selectFieldSpell(state);
            }
        },
        .rune_attach => {
            if (state.is_s2) {
                const slots = state.s2_bag_len;
                state.slot = @min(state.slot, slots -| 1);
                if (slots > 0) {
                    nav.cycleUpDown(&state.slot, slots, input.field.menu_direction);
                    if (input.field.action) {
                        state.yes = false;
                        state.phase = .confirm_rune_attach;
                    }
                }
                return;
            }
            nav.cycleLeftRight(&state.member, game.progress.party.len, input.left, input.right);
            const slots = game.progress.party.at(state.member).inventory.count();
            state.slot = @min(state.slot, slots -| 1);
            if (slots > 0) {
                nav.cycleUpDown(&state.slot, slots, input.field.menu_direction);
                if (input.field.action) {
                    state.yes = false;
                    state.phase = .confirm_rune_attach;
                }
            }
        },
        .confirm_rune_attach, .confirm_rune_remove => {
            nav.toggleConfirm(&state.yes, input);
            if (input.field.action) {
                if (!state.yes) {
                    state.phase = if (state.phase == .confirm_rune_attach) .rune_attach else .rune_service;
                } else if (state.is_s2) {
                    const combat = state.combat.?;
                    const profile = combat.partyProfile(state.target);
                    if (state.phase == .confirm_rune_attach) {
                        const slots = combat.characterAt(state.target).rune_slots;
                        const free_slot: ?@import("battle").RuneSlot = if (slots.right_hand == null)
                            .right_hand
                        else if (slots.left_hand == null)
                            .left_hand
                        else if (slots.head == null)
                            .head
                        else
                            null;
                        if (profile.rune_locked) {
                            state.message = "This rune cannot be removed or replaced.";
                        } else if (free_slot == null) {
                            state.message = "Remove a current rune first.";
                        } else if (state.slot >= state.s2_bag_len) {
                            state.message = "No usable rune or crystal was selected.";
                        } else if (pause.State.s2RuneIndex(combat, state.s2_bag_buf[state.slot])) |rune_idx| {
                            combat.attachRuneSlot(state.target, free_slot.?, rune_idx) catch {
                                state.message = "No usable rune or crystal was selected.";
                                state.member = state.target;
                                state.character_page = .rune_service;
                                state.phase = .character_notice;
                                return;
                            };
                            combat.refreshMagicCapacity(state.target);
                            _ = state.s2BagRemove(state.slot);
                            state.message = "Rune changed. Spell charges preserved.";
                        } else state.message = "No usable rune or crystal was selected.";
                    } else {
                        const slots = combat.characterAt(state.target).rune_slots;
                        const remove_slot: ?@import("battle").RuneSlot = if (slots.right_hand != null)
                            .right_hand
                        else if (slots.left_hand != null)
                            .left_hand
                        else if (slots.head != null)
                            .head
                        else
                            null;
                        if (profile.rune_locked) {
                            state.message = "This rune cannot be removed or replaced.";
                        } else if (remove_slot != null or combat.characterAt(state.target).rune != null) {
                            if (state.s2_bag_len >= state.s2_bag_buf.len) {
                                state.message = "Make room in the party bag first.";
                            } else {
                                const removed_idx = if (remove_slot) |sl| blk: {
                                    const ri = slots.slot(sl).?;
                                    combat.detachRuneSlot(state.target, sl) catch {
                                        state.message = "This rune cannot be removed or replaced.";
                                        state.member = state.target;
                                        state.character_page = .rune_service;
                                        state.phase = .character_notice;
                                        return;
                                    };
                                    break :blk ri;
                                } else blk: {
                                    const ri = combat.characterAt(state.target).rune.?;
                                    combat.characterMut(state.target).rune = null;
                                    break :blk ri;
                                };
                                const def = combat.content.systems.?.runes[removed_idx];
                                _ = state.s2BagPush(.{
                                    .category = 2,
                                    .index = pause.State.s2ParseId("s2_embl_", def.id) orelse 0,
                                    .name = def.name,
                                    .price = 0,
                                });
                                state.message = "Rune changed. Spell charges preserved.";
                            }
                        } else state.message = "No usable rune or crystal was selected.";
                    }
                    state.member = state.target;
                    state.character_page = .rune_service;
                    state.phase = .character_notice;
                } else {
                    state.message = "Rune changed. Spell charges preserved.";
                    const result = if (state.phase == .confirm_rune_attach)
                        state.combat.?.attachRune(state.target, state.member, state.slot)
                    else
                        state.combat.?.detachRune(state.target);
                    result catch |err| {
                        state.message = switch (err) {
                            error.RuneLocked => "This rune cannot be removed or replaced.",
                            error.RuneOccupied => "Remove the current rune first.",
                            error.IncompatibleRune => "This character cannot use that rune.",
                            error.InventoryFull => "Make room in this member's bag first.",
                            else => "No usable rune or crystal was selected.",
                        };
                    };
                    state.member = state.target;
                    state.character_page = .rune_service;
                    state.phase = .character_notice;
                }
            }
        },
        else => unreachable,
    }
}
