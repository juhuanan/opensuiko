//! Setup/preferences menu row navigation and adjustment.
const pause = @import("../pause_menu.zig");
const nav = @import("navigation.zig");

pub const base_row_count: usize = 8;

pub fn handle(state: *pause.State, input: pause.Input) pause.Effect {
    if (input.field.cancel or input.menu) {
        state.phase = .root;
        return .none;
    }
    const row_count: usize = if (state.is_s2) base_row_count + 3 else base_row_count;
    if (state.setup_row >= row_count) state.setup_row = 0;
    nav.cycleUpDown(&state.setup_row, row_count, input.field.menu_direction);
    if (state.setup_row < base_row_count) {
        if (input.left or input.right or input.field.action) {
            if (state.setup_row == 7) {
                state.stepShaderChoice(!input.left);
            } else {
                state.preferences.adjust(state.setup_row, !input.left);
            }
            return .settings_changed;
        }
    } else if (input.field.action) {
        return switch (state.setup_row) {
            base_row_count => .s2_rename_castle,
            base_row_count + 1 => .s2_rename_army,
            base_row_count + 2 => .s2_open_tablet,
            else => .none,
        };
    }
    return .none;
}
