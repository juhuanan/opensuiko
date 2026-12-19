//! Window/controller polling, text entry, and per-tick input accumulation.
const std = @import("std");
const rl = @import("raylib");
const raylib_app = @import("raylib_app");
const controller_platform = @import("platform_views").controller_platform;
const field = @import("field");
const battle = @import("battle");
const pause = @import("pause_menu");
const recovery_layer = @import("platform_recovery");
const journey = @import("journey");
const dice_view = @import("dice_view");

pub const FrameInput = struct {
    safe: recovery_layer.Sample,
    erase_key: bool,
    title_text: []const u8,
    cycle_shader: bool = false,
    reload_shaders: bool = false,
    toggle_tuner: bool = false,
    tuner_reset: bool = false,
    tuner_close: bool = false,
};

pub const InputState = struct {
    menu_input: pause.Input = .{},
    battle_input: battle.Input = .{},
    dice_sampler: journey.dice.Entry.Sampler = .{},
    dice_input: journey.dice.Entry.Controls = .{},
    party_sampler: journey.party_selection.selector.Sampler = .{},
    collision: bool = false,
    controller: controller_platform.State = .{},
    recovery: recovery_layer.Recovery = .{ .mode = .field },
    typed: [32]u8 = undefined,
    typed_len: usize = 0,

    pub fn pollFocused(self: *InputState, title_phase: @FieldType(pause.title.State, "phase"), state: *const journey.State, frame_seconds: f32) FrameInput {
        const pad = self.controller.poll(frame_seconds);
        self.recovery.device(self.controller.device != null, self.controller.device);
        self.dice_input.merge(dice_view.poll(&self.dice_sampler, title_phase == .playing and state.dice_game != null, self.controller.device));
        const s2_naming = title_phase == .playing and state.s2_naming != null;
        const gameplay_naming = state.menu.phase == .name_save or s2_naming;
        const naming = gameplay_naming or title_phase == .hero_name;
        while (true) {
            const character = rl.getCharPressed();
            if (character == 0) break;
            if (!naming or character < 32) continue;
            if (s2_naming or title_phase == .hero_name) {
                if (character <= 0x10FFFF) {
                    const cp: u21 = @intCast(character);
                    if (std.unicode.utf8ValidCodepoint(cp)) {
                        var utf8_buf: [4]u8 = undefined;
                        const encoded = std.unicode.utf8Encode(cp, &utf8_buf) catch 0;
                        if (encoded > 0 and self.typed_len + encoded <= self.typed.len) {
                            @memcpy(self.typed[self.typed_len .. self.typed_len + encoded], utf8_buf[0..encoded]);
                            self.typed_len += encoded;
                        }
                    }
                }
            } else if (character <= 126 and self.typed_len < self.typed.len) {
                self.typed[self.typed_len] = @intCast(character);
                self.typed_len += 1;
            }
        }
        const erase_key = rl.isKeyPressed(.backspace) or rl.isKeyPressedRepeat(.backspace);
        self.menu_input.text = if (gameplay_naming) self.typed[0..self.typed_len] else &.{};
        self.menu_input.erase = self.menu_input.erase or (gameplay_naming and erase_key);
        if (rl.isKeyPressed(.f2)) self.collision = !self.collision;
        const nav: @TypeOf(pad.navigation) = if (naming)
            if (pad.navigation == .up or rl.isKeyPressed(.up)) .up else if (pad.navigation == .down or rl.isKeyPressed(.down)) .down else if (pad.navigation == .left or rl.isKeyPressed(.left)) .left else if (pad.navigation == .right or rl.isKeyPressed(.right)) .right else null
        else if (pad.navigation == .up or raylib_app.anyKeyPressed(.up, .w)) .up else if (pad.navigation == .down or raylib_app.anyKeyPressed(.down, .s)) .down else if (pad.navigation == .left or raylib_app.anyKeyPressed(.left, .a)) .left else if (pad.navigation == .right or raylib_app.anyKeyPressed(.right, .d)) .right else null;
        const scheme = state.menu.preferences.controls;
        const alt_confirm = switch (scheme) {
            .classic => state.mode == .field and rl.isKeyPressed(.space),
            .modern => rl.isKeyPressed(.space) or rl.isKeyPressed(.e),
            .ergonomic => rl.isKeyPressed(.j) or rl.isKeyPressed(.space),
        };
        const alt_cancel = switch (scheme) {
            .classic => false,
            .modern => rl.isKeyPressed(.backspace) or rl.isKeyPressed(.q),
            .ergonomic => rl.isKeyPressed(.k),
        };
        const alt_menu = switch (scheme) {
            .classic => false,
            .modern => rl.isKeyPressed(.m),
            .ergonomic => rl.isKeyPressed(.i),
        };
        const raw = recovery_layer.Sample{
            .direction = raylib_app.heldDirection(field.Direction) orelse pad.direction,
            .navigation = nav,
            .confirm = pad.confirm or (if (naming) rl.isKeyPressed(.enter) else raylib_app.anyKeyPressed(.z, .enter) or alt_confirm),
            .cancel = pad.cancel or (if (naming) rl.isKeyPressed(.escape) else raylib_app.anyKeyPressed(.x, .escape) or alt_cancel),
            .menu = pad.menu or (if (naming) false else raylib_app.anyKeyPressed(.tab, .escape) or alt_menu),
            .physical_up = pad.physical_up,
        };
        const safe = self.recovery.frame(raw);
        const title_text = if (title_phase == .hero_name) self.typed[0..self.typed_len] else &.{};
        return .{
            .safe = safe,
            .erase_key = erase_key,
            .title_text = title_text,
            .cycle_shader = !naming and rl.isKeyPressed(.f8),
            .reload_shaders = !naming and rl.isKeyPressed(.f9),
            .toggle_tuner = !naming and rl.isKeyPressed(.f10),
            .tuner_reset = !naming and rl.isKeyPressed(.r),
            .tuner_close = !naming and (rl.isKeyPressed(.escape) or rl.isKeyPressed(.x)),
        };
    }

    pub fn accumulateGameplay(self: *InputState, safe: recovery_layer.Sample) void {
        const up = safe.navigation == .up;
        const down = safe.navigation == .down;
        const left = safe.navigation == .left;
        const right = safe.navigation == .right;
        self.menu_input.field.direction = safe.direction;
        self.menu_input.field.action = self.menu_input.field.action or safe.confirm;
        self.menu_input.field.cancel = self.menu_input.field.cancel or safe.cancel;
        if (up) self.menu_input.field.menu_direction = .up;
        if (down) self.menu_input.field.menu_direction = .down;
        self.menu_input.menu = self.menu_input.menu or safe.menu;
        self.menu_input.left = self.menu_input.left or left;
        self.menu_input.right = self.menu_input.right or right;
        self.battle_input.up = self.battle_input.up or up;
        self.battle_input.down = self.battle_input.down or down;
        self.battle_input.left = self.battle_input.left or left;
        self.battle_input.right = self.battle_input.right or right;
        self.battle_input.confirm = self.battle_input.confirm or safe.confirm;
        self.battle_input.cancel = self.battle_input.cancel or safe.cancel;
    }

    pub fn samplePartySelection(self: *InputState) journey.party_selection.selector.Sampler.Sample {
        const held = dice_view.pollHeld(self.controller.device);
        return self.party_sampler.sample(.{
            .up = held.up,
            .down = held.down,
            .left = held.left,
            .right = held.right,
            .confirm = held.confirm,
            .cancel = held.cancel,
        });
    }

    pub fn clearStepEdges(self: *InputState, direction: ?field.Direction) void {
        self.typed_len = 0;
        self.menu_input = .{ .field = .{ .direction = direction } };
        self.battle_input = .{};
    }

    pub fn clearUnfocused(self: *InputState) void {
        _ = self.dice_sampler.sample(.{}, false, null);
        self.dice_input = .{};
        self.controller = .{};
        self.typed_len = 0;
        self.menu_input = .{};
        self.battle_input = .{};
    }

    pub fn resetForGameplay(self: *InputState, clear_edges: bool) void {
        self.controller = .{};
        if (clear_edges) {
            self.recovery = .{ .mode = .field };
            self.menu_input = .{};
            self.battle_input = .{};
            self.typed_len = 0;
        } else {
            _ = self.recovery.begin(.field);
        }
    }
};
