//! Setup/preferences menu row navigation and adjustment.
const pause = @import("../pause_menu.zig");
const nav = @import("navigation.zig");

pub fn handle(state: *pause.State, input: pause.Input) pause.Effect {
    if (input.field.cancel or input.menu) {
        state.phase = .root;
        return .none;
    }
    const row_count: usize = if (state.is_s2) 8 else 5;
    if (state.setup_row >= row_count) state.setup_row = 0;
    nav.cycleUpDown(&state.setup_row, row_count, input.field.menu_direction);
    if (state.setup_row < 5) {
        if (input.left or input.right or input.field.action) {
            state.preferences.adjust(state.setup_row, !input.left);
            return .settings_changed;
        }
    } else if (input.field.action) {
        return switch (state.setup_row) {
            5 => .s2_rename_castle,
            6 => .s2_rename_army,
            7 => .s2_open_tablet,
            else => .none,
        };
    }
    return .none;
}
