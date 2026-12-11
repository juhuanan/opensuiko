const std = @import("std");
const rl = @import("raylib");
const ui = @import("ui");
const war = @import("war");
const view = @import("war_view");

pub const ExternalBackdrop = struct {
    battlefield: ?rl.Texture2D = null,
    sky: ?rl.Texture2D = null,

    pub fn deinit(self: *ExternalBackdrop) void {
        if (self.battlefield) |tex| rl.unloadTexture(tex);
        if (self.sky) |tex| rl.unloadTexture(tex);
        self.* = .{};
    }
};

pub const Platform = struct {
    texture: rl.Texture2D,
    frame: view.Frame,

    pub fn init() !Platform {
        var frame: view.Frame = undefined;
        @memset(&frame.pixels, .{ .r = 0, .g = 0, .b = 0, .a = 255 });
        const image: rl.Image = .{
            .data = &frame.pixels,
            .width = view.width,
            .height = view.height,
            .mipmaps = 1,
            .format = .uncompressed_r8g8b8a8,
        };
        return .{ .texture = try rl.loadTextureFromImage(image), .frame = frame };
    }

    pub fn deinit(self: *Platform) void {
        rl.unloadTexture(self.texture);
        self.* = undefined;
    }

    pub fn draw(self: *Platform, model: *const view.View, engine: *const war.Engine, command_index: u8, result_hint: []const u8, context: *const ui.Context) !void {
        return self.drawWithBackdrop(model, engine, command_index, result_hint, context, .{});
    }

    pub fn drawWithBackdrop(
        self: *Platform,
        model: *const view.View,
        engine: *const war.Engine,
        command_index: u8,
        result_hint: []const u8,
        context: *const ui.Context,
        backdrop: ExternalBackdrop,
    ) !void {
        if (backdrop.battlefield) |bf| {
            const dst: rl.Rectangle = .{ .x = 0, .y = 0, .width = @floatFromInt(view.width), .height = @floatFromInt(view.height) };
            rl.drawTexturePro(bf, .{ .x = 0, .y = 0, .width = @floatFromInt(bf.width), .height = @floatFromInt(bf.height) }, dst, .{ .x = 0, .y = 0 }, 0, .white);
            if (backdrop.sky) |sky| {
                rl.drawTexturePro(sky, .{ .x = 0, .y = 0, .width = @floatFromInt(sky.width), .height = @floatFromInt(sky.height) }, dst, .{ .x = 0, .y = 0 }, 0, .white);
            }
            try model.renderForeground(engine, &self.frame);
        } else {
            try model.render(engine, &self.frame);
        }
        rl.updateTexture(self.texture, &self.frame.pixels);
        rl.drawTexture(self.texture, 0, 0, .white);
        context.panel(0, 0, view.width, 23);
        context.numberText("{s}  {d}", .{ context.label(.war, "Liberation Army", "Liberation Army"), engine.sides[0].remaining }, 8, 5, 12, .ray_white);
        context.numberText("{s}  {d}", .{ context.label(.war, "Imperial Army", "Imperial Army"), engine.sides[1].remaining }, 168, 5, 12, .ray_white);
        if (engine.script) |script| {
            const rows = model.scenario.script;
            if ((engine.scenario.selector == 2 or engine.scenario.selector == 4) and rows.len >= 3) {
                const row = rows[rows.len - 3 + @min(script.confirmations, 2)];
                if (row.text) |text| context.multilineText(context.label(.war, text, text), 78, 180, 12, 10, .ray_white);
            } else if (engine.phase == .result) {
                for (rows) |row| if (row.text) |text| {
                    if (std.mem.indexOf(u8, text, "Congratulations") != null) {
                        context.multilineText(context.label(.war, text, text), 78, 180, 12, 10, .ray_white);
                        break;
                    }
                };
            }
            if (engine.phase == .scripted and script.phase == engine.scenario.lifecycle.wait_phase) {
                context.text(context.label(.war, "confirm", "Confirm"), 78, 216, 12, .gold);
            }
        } else {
            context.numberText("Troops {d}", .{engine.troops[0]}, 78, 180, 12, .light_gray);
            if (engine.scouted_attack) |attack| context.numberText("Scout: {s}", .{engine.scenario.attacks[attack].name}, 166, 180, 10, .gold);
            if (engine.selected_index < model.scenario.roster.len) if (model.scenario.roster[engine.selected_index].name) |name| context.text(name, 78, 194, 10, .light_gray);
            const names = [_][]const u8{ "Charge", "Bow", "Magic", "Special" };
            const commands = [_]war.Command{ .charge, .bow, .magic, .special };
            for (names, 0..) |name, index| {
                const selected = index == command_index;
                const available = view.commandAvailable(engine, commands[index]);
                context.text(context.label(.war, @tagName(commands[index]), name), 78 + @as(i32, @intCast(index)) * 60, 216, 10, if (selected) .gold else if (available) .light_gray else .dark_gray);
            }
        }
        if (engine.phase == .result) {
            const result = engine.result.?;
            context.panel(64, 68, 192, 92);
            const outcome: []const u8 = switch (result.outcome) {
                .side0_victory, .forced_victory => "Victory",
                .side1_victory, .forced_defeat => "Defeat",
                .scripted_completion => "Battle complete",
            };
            context.text(context.label(.war, outcome, outcome), 82, 79, 18, .gold);
            context.numberText("Losses {d} / {d}", .{ result.casualties[0], result.casualties[1] }, 82, 110, 12, .light_gray);
            context.text(context.label(.war, result_hint, result_hint), 82, 134, 10, .ray_white);
        }
    }
};
