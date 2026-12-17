//! Vault storage deposit/withdrawal service flow.
const field = @import("field");
const pause = @import("../../pause_menu.zig");
const nav = @import("../navigation.zig");

pub fn handle(state: *pause.State, game: *field.State, input: pause.Input) void {
    if (state.is_s2) {
        switch (state.phase) {
            .storage => {
                nav.cycleUpDown(&state.service_action, 3, input.field.menu_direction);
                if (input.field.action) {
                    if (state.service_action == 2) {
                        state.phase = nav.leaveFacility(state);
                    } else {
                        state.storage_withdraw = state.service_action == 1;
                        state.phase = .storage_items;
                        state.member = 0;
                        state.slot = 0;
                    }
                }
            },
            .storage_items => {
                const count = if (state.storage_withdraw) state.s2_storage_len else state.s2_bag_len;
                if (count == 0) {
                    state.slot = 0;
                    return;
                }
                state.slot = @min(state.slot, count - 1);
                nav.cycleUpDown(&state.slot, count, input.field.menu_direction);
                if (input.field.action) {
                    state.phase = .confirm_storage;
                    state.yes = false;
                }
            },
            .confirm_storage => {
                nav.toggleConfirm(&state.yes, input);
                if (input.field.action) {
                    if (!state.yes) {
                        state.phase = .storage_items;
                    } else if (state.storage_withdraw) {
                        if (state.s2_bag_len >= state.s2_bag_buf.len) {
                            state.message = "Your bag is full.";
                        } else if (state.s2StorageRemove(state.slot)) |item| {
                            _ = state.s2BagPush(item);
                            state.slot = @min(state.slot, state.s2_storage_len -| 1);
                            state.message = "Item withdrawn.";
                        } else {
                            state.message = "Nothing to withdraw.";
                        }
                        state.phase = .storage_notice;
                    } else {
                        if (state.s2_storage_len >= state.s2_storage_buf.len) {
                            state.message = "Your warehouse is full.";
                        } else if (state.s2BagRemove(state.slot)) |item| {
                            _ = state.s2StoragePush(item);
                            state.slot = @min(state.slot, state.s2_bag_len -| 1);
                            state.message = "Item deposited.";
                        } else {
                            state.message = "Nothing to deposit.";
                        }
                        state.phase = .storage_notice;
                    }
                }
            },
            .storage_notice => if (input.field.action) {
                state.phase = .storage_items;
            },
            else => unreachable,
        }
        return;
    }
    switch (state.phase) {
        .storage => {
            nav.cycleUpDown(&state.service_action, 3, input.field.menu_direction);
            if (input.field.action) {
                if (state.service_action == 2) {
                    state.phase = nav.leaveFacility(state);
                } else {
                    state.storage_withdraw = state.service_action == 1;
                    state.phase = .storage_items;
                    state.member = 0;
                    state.slot = 0;
                }
            }
        },
        .storage_items => {
            nav.cycleLeftRight(&state.member, game.progress.party.len, input.left, input.right);
            const count = if (state.storage_withdraw) game.progress.storage.count() else game.progress.party.at(state.member).inventory.count();
            if (count == 0) {
                state.slot = 0;
                return;
            }
            state.slot = @min(state.slot, count - 1);
            nav.cycleUpDown(&state.slot, count, input.field.menu_direction);
            if (input.field.action) {
                state.storage_id = if (state.storage_withdraw) game.progress.storage.itemAt(state.slot) else game.progress.party.at(state.member).inventory.slots[state.slot].?.id;
                state.phase = .confirm_storage;
                state.yes = false;
            }
        },
        .confirm_storage => {
            nav.toggleConfirm(&state.yes, input);
            if (input.field.action) {
                if (!state.yes) {
                    state.phase = .storage_items;
                } else {
                    const result = if (state.storage_withdraw)
                        game.progress.storage.withdraw(&game.progress.party.at(state.member).inventory, state.storage_id.?)
                    else
                        state.combat.?.depositToStorage(&game.progress.storage, state.member, state.slot);
                    if (result) |_| {
                        state.message = if (state.storage_withdraw) "Item withdrawn." else "Item deposited.";
                    } else |err| state.message = switch (err) {
                        error.StorageFull => "Already storing 254 of this item.",
                        error.InventoryFull => "This member's inventory is full.",
                        error.EquippedItem => "Remove worn equipment before storing it.",
                        error.AppraisalRequired => "Appraise the urn before storing it.",
                        else => "The transfer could not be completed.",
                    };
                    state.phase = .storage_notice;
                }
            }
        },
        .storage_notice => if (input.field.action) {
            state.phase = .storage_items;
        },
        else => unreachable,
    }
}
