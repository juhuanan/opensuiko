//! Platform view modules consumed by the Journey frame loop.
pub const audio = @import("audio.zig");
pub const battle_spell_view = @import("battle/battle_spell_view.zig");
pub const battle_trial_view = @import("battle/battle_trial_view.zig");
pub const controller_platform = @import("controller_platform.zig");
pub const field_view = @import("field/field_view.zig");
pub const item_overload_view = @import("item_overload_view.zig");
pub const menu_view = @import("menu_view.zig");
pub const movie_player = @import("movie_player.zig");
pub const party_view = @import("party_view.zig");
pub const side_game_view = @import("side_game_view.zig");
pub const title_view = @import("title_view.zig");
pub const s2_material_view = @import("battle/s2_research/s2_material_view.zig");
