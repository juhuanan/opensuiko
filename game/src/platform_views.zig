//! Platform view modules consumed by the Journey frame loop.
pub const audio = @import("platform/audio.zig");
pub const battle_spell_view = @import("battle/battle_spell_view.zig");
pub const battle_trial_view = @import("battle/battle_trial_view.zig");
pub const controller_platform = @import("platform/controller_platform.zig");
pub const field_view = @import("field/field_view.zig");
pub const item_overload_view = @import("platform/item_overload_view.zig");
pub const menu_view = @import("platform/menu_view.zig");
pub const movie_player = @import("platform/movie_player.zig");
pub const party_view = @import("platform/party_view.zig");
pub const side_game_view = @import("platform/side_game_view.zig");
pub const title_view = @import("platform/title_view.zig");
