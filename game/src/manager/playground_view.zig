//! Raylib 640x480 viewport renderer for the Combat, Duel, and War Playground tab.
const std = @import("std");
const battle = @import("battle");
const gui = @import("gui.zig");
const journey = @import("journey");
const journey_boot = @import("journey_boot");
const journey_content = @import("journey_content");
const playground = @import("manager_playground");
const raylib_app = @import("raylib_app");
const rl = @import("raylib");
const ui = @import("ui");
const views = @import("platform_views");
const war_content = @import("war_content");
const war_manifest_data = @import("war_manifest_data");
const war_view = @import("war_view");
const war_view_platform = @import("war_view_platform");

const battle_trial_view = views.battle_trial_view;
const battle_spell_view = views.battle_spell_view;
const duel_presentation = journey_content.duel_presentation;

pub const SandboxRenderer = struct {
    gpa: std.mem.Allocator,
    canvas: rl.RenderTexture2D,
    war_canvas: rl.RenderTexture2D,
    atlas: ?rl.Texture2D = null,
    actors: ?rl.Texture2D = null,
    floor: ?rl.Texture2D = null,
    battle_ground: ?rl.Texture2D = null,
    effect_atlas: ?rl.Texture2D = null,
    duel_atlas: ?rl.Texture2D = null,
    dynamic_effect: battle_spell_view.DynamicTexture,
    war_platform: ?war_view_platform.Platform = null,
    war_manifest: ?war_content.ParsedManifest = null,
    war_view_model: ?war_view.View = null,
    war_backdrop: war_view_platform.ExternalBackdrop = .{},
    cached_war_id: [64]u8 = @splat(0),
    cached_war_len: usize = 0,

    pub fn init(gpa: std.mem.Allocator, pg: *const playground.Playground) !SandboxRenderer {
        const path = pg.boot.path;
        var self: SandboxRenderer = .{
            .gpa = gpa,
            .canvas = try raylib_app.loadPointCanvas(640, 480),
            .war_canvas = try raylib_app.loadPointCanvas(war_view.width, war_view.height),
            .dynamic_effect = try battle_spell_view.DynamicTexture.init(),
        };
        errdefer self.deinit();

        self.atlas = raylib_app.loadPointTexture(gpa, path, "atlas.png") catch null;
        self.actors = raylib_app.loadPointTexture(gpa, path, "battle/actors.png") catch null;
        self.floor = raylib_app.loadPointTexture(gpa, path, "battle/floor.png") catch null;
        self.battle_ground = raylib_app.loadPointTexture(gpa, path, "battle/ground.png") catch null;
        self.effect_atlas = if (pg.state.combat.spell_scenes != null)
            raylib_app.loadPointTexture(gpa, path, "battle/spell_effects.png") catch null
        else
            null;
        self.duel_atlas = if (pg.boot.bundle.duel_art != null)
            raylib_app.loadPointTexture(gpa, path, duel_presentation.atlas_path) catch null
        else
            null;
        return self;
    }

    pub fn deinit(self: *SandboxRenderer) void {
        self.war_backdrop.deinit();
        if (self.war_platform) |*p| p.deinit();
        if (self.war_manifest) |m| m.deinit();
        self.dynamic_effect.deinit();
        if (self.duel_atlas) |t| rl.unloadTexture(t);
        if (self.effect_atlas) |t| rl.unloadTexture(t);
        if (self.battle_ground) |t| rl.unloadTexture(t);
        if (self.floor) |t| rl.unloadTexture(t);
        if (self.actors) |t| rl.unloadTexture(t);
        if (self.atlas) |t| rl.unloadTexture(t);
        rl.unloadRenderTexture(self.war_canvas);
        rl.unloadRenderTexture(self.canvas);
    }

    fn loadWarScenarioResources(self: *SandboxRenderer, root: []const u8, scenario_id: []const u8) !void {
        if (self.war_manifest == null) self.war_manifest = try war_content.load(self.gpa, war_manifest_data.zon);
        if (self.war_platform == null) self.war_platform = try war_view_platform.Platform.init();
        if (self.war_view_model == null or !std.mem.eql(u8, self.cached_war_id[0..self.cached_war_len], scenario_id)) {
            self.war_view_model = try war_view.View.init(self.war_manifest.?.value, scenario_id);
            self.war_backdrop.deinit();
            const bf_rel = std.fmt.allocPrint(self.gpa, "war/scenarios/{s}_battlefield.png", .{scenario_id}) catch "";
            defer if (bf_rel.len > 0) self.gpa.free(bf_rel);
            if (bf_rel.len > 0) {
                self.war_backdrop.battlefield = raylib_app.loadPointTexture(self.gpa, root, bf_rel) catch null;
            }
            const sky_rel = std.fmt.allocPrint(self.gpa, "war/scenarios/{s}_sky.png", .{scenario_id}) catch "";
            defer if (sky_rel.len > 0) self.gpa.free(sky_rel);
            if (sky_rel.len > 0) {
                self.war_backdrop.sky = raylib_app.loadPointTexture(self.gpa, root, sky_rel) catch null;
            }
            const copy_len = @min(scenario_id.len, self.cached_war_id.len);
            @memcpy(self.cached_war_id[0..copy_len], scenario_id[0..copy_len]);
            self.cached_war_len = copy_len;
        }
    }

    pub fn renderToCanvas(self: *SandboxRenderer, pg: *const playground.Playground, utf8_font: ?rl.Font) void {
        const ui_ctx: ui.Context = .{
            .source = if (pg.boot.bundle.ui != null and self.atlas != null) .{ .font = &pg.boot.bundle.ui.?, .atlas = self.atlas.? } else null,
            .utf8_font = utf8_font,
            .appearance = .{},
        };

        if (pg.state.mode == .war) {
            if (pg.state.s2_active_war == null) if (pg.state.active_war) |*aw| {
                self.loadWarScenarioResources(pg.boot.path, aw.session.engine.scenario.id) catch {};
                if (self.war_platform != null and self.war_view_model != null) {
                    rl.beginTextureMode(self.war_canvas);
                    rl.clearBackground(.black);
                    self.war_platform.?.drawWithBackdrop(&self.war_view_model.?, &aw.session.engine, aw.session.command_index, "Confirm", &ui_ctx, self.war_backdrop) catch {};
                    rl.endTextureMode();
                }
            };
        }

        rl.beginTextureMode(self.canvas);
        defer rl.endTextureMode();
        rl.clearBackground(.{ .r = 12, .g = 15, .b = 24, .a = 255 });

        switch (pg.state.mode) {
            .battle, .defeat => {
                if (self.actors != null and self.floor != null) {
                    battle_trial_view.draw(&ui_ctx, &pg.state.combat, self.actors.?, self.floor.?, self.battle_ground, self.effect_atlas, &self.dynamic_effect);
                } else {
                    drawFallbackBattle(&ui_ctx, pg);
                }
            },
            .duel => self.drawDuel(&ui_ctx, pg),
            .war => self.drawWar(&ui_ctx, pg),
            else => {
                ui_ctx.panel(48, 120, 544, 220);
                ui_ctx.text("Combat / Duel / War Playground", 72, 148, 22, .gold);
                ui_ctx.text("Select a scenario on the left and click Launch (or double-click).", 72, 198, 14, .ray_white);
                ui_ctx.text("Battle controls: Arrows + Z/Enter + X/Esc", 72, 232, 14, .light_gray);
                ui_ctx.text("Debug controls: Step 1 / 10 ticks, Seed, Level +/-, Heal, 1-HP", 72, 260, 14, .light_gray);
            },
        }
    }

    fn drawFallbackBattle(ui_ctx: *const ui.Context, pg: *const playground.Playground) void {
        ui_ctx.panel(12, 12, 616, 456);
        ui_ctx.numberText("Battle Phase: {s}", .{@tagName(pg.state.combat.phase)}, 28, 30, 18, .gold);
        for (0..pg.state.combat.enemyCount()) |i| {
            ui_ctx.numberText("Enemy {d}: {s} HP {d}", .{ i + 1, pg.state.combat.name(pg.state.combat.partyCount() + i), pg.state.combat.enemy_hp[i] }, 28, 70 + @as(i32, @intCast(i)) * 22, 14, .ray_white);
        }
    }

    fn drawDuel(self: *SandboxRenderer, ui_ctx: *const ui.Context, pg: *const playground.Playground) void {
        const active = &(pg.state.active_duel orelse return);
        const left_name = active.state.fighterName(0);
        const right_name = active.state.fighterName(1);
        ui_ctx.window(12, 6, 616, 38);
        ui_ctx.numberText("{s} vs {s}   Round {d}", .{ left_name, right_name, active.state.round }, 24, 16, 16, .gold);

        const duel_scene = if (self.duel_atlas != null and pg.boot.bundle.duel_art != null)
            pg.boot.bundle.duel_art.?.scene(active.state.duel.id)
        else
            null;
        if (duel_scene != null and self.duel_atlas != null) {
            const sc = duel_scene.?;
            if (sc.backdrop) |bd| {
                rl.drawTexturePro(self.duel_atlas.?, .{ .x = @floatFromInt(bd.x), .y = @floatFromInt(bd.y), .width = @floatFromInt(bd.w), .height = @floatFromInt(bd.h) }, .{ .x = 12, .y = 48, .width = 616, .height = 154 }, .{ .x = 0, .y = 0 }, 0, .white);
            }
        }
        for ([_]usize{ 0, 1 }, [_]i32{ 12, 324 }) |idx, cx| {
            const f = active.state.fighters[idx];
            ui_ctx.window(cx, 48, 304, 154);
            ui_ctx.text(if (idx == 0) left_name else right_name, cx + 16, 64, 18, if (idx == 0) .gold else .ray_white);
            ui_ctx.text(if (idx == 0) "Player" else "Opponent", cx + 16, 90, 12, .light_gray);
            ui_ctx.numberText("HP {d}/{d}   ATK {d}  DEF {d}", .{ f.hp, f.maximum_hp, f.attack, f.defense }, cx + 16, 118, 15, .ray_white);
            const bar_w: i32 = 260;
            const clamp_hp = @max(@as(i32, 0), @min(f.hp, f.maximum_hp));
            const fill_w: i32 = if (f.maximum_hp > 0) @intCast(@divTrunc(@as(i64, clamp_hp) * bar_w, f.maximum_hp)) else 0;
            rl.drawRectangle(cx + 16, 148, bar_w, 14, .{ .r = 35, .g = 18, .b = 22, .a = 255 });
            if (fill_w > 0) rl.drawRectangle(cx + 16, 148, fill_w, 14, .{ .r = 65, .g = 200, .b = 95, .a = 255 });
            rl.drawRectangleLines(cx + 16, 148, bar_w, 14, .light_gray);
        }

        ui_ctx.window(12, 208, 616, 114);
        ui_ctx.multilineText(ui_ctx.label(.duel, active.state.cue(), active.state.cue()), 26, 224, 22, 16, .ray_white);
        if (pg.reveal_duel_tell) {
            ui_ctx.numberText("[DEBUG AI] Opponent intends: {s}", .{@tagName(active.state.opponent)}, 26, 286, 15, .orange);
        }

        ui_ctx.window(12, 328, 616, 140);
        const labels = [_][]const u8{ "Attack", "Defend", "Desperate Attack" };
        for (labels, 0..) |lbl, idx| {
            const selected = @backingInt(active.state.selected) == idx;
            const row_y = 344 + @as(i32, @intCast(idx)) * 28;
            if (selected) ui_ctx.selection(22, row_y - 4, 250, 24);
            ui_ctx.numberText("{s}{s}", .{ if (selected) "> " else "  ", lbl }, 30, row_y, 16, if (selected) .gold else .ray_white);
        }
        if (active.state.phase == .finished) {
            const won = (active.state.outcome orelse .defeat) == .victory;
            ui_ctx.panel(300, 356, 312, 64);
            ui_ctx.text(if (won) "Duel won!" else "Duel lost!", 320, 376, 18, .gold);
        }
    }

    fn drawWar(self: *SandboxRenderer, ui_ctx: *const ui.Context, pg: *const playground.Playground) void {
        if (pg.state.s2_active_war) |*s2_war| {
            ui_ctx.window(12, 6, 616, 38);
            ui_ctx.numberText("S2 Tactical War #{d}   Turn {d}   Allies {d} vs Enemies {d}", .{
                s2_war.selector,
                s2_war.turn,
                s2_war.activeCount(0),
                s2_war.activeCount(1),
            }, 24, 16, 15, .gold);
            ui_ctx.window(12, 48, 616, 224);
            for (0..12) |gy| {
                for (0..15) |gx| {
                    const tx = 30 + @as(i32, @intCast(gx)) * 38;
                    const ty = 58 + @as(i32, @intCast(gy)) * 17;
                    const even = ((gx + gy) & 1) == 0;
                    rl.drawRectangle(tx, ty, 37, 16, if (even) .{ .r = 34, .g = 62, .b = 42, .a = 255 } else .{ .r = 38, .g = 68, .b = 46, .a = 255 });
                    rl.drawRectangleLines(tx, ty, 37, 16, .{ .r = 50, .g = 80, .b = 56, .a = 255 });
                }
            }
            for (0..2) |side| {
                for (s2_war.units[side], 0..) |u, idx| {
                    if (!u.active) continue;
                    const px = 31 + @min(@as(i32, 14), @as(i32, u.x)) * 38;
                    const py = 59 + @min(@as(i32, 11), @as(i32, u.y)) * 17;
                    rl.drawRectangle(px, py, 35, 14, if (side == 0) .{ .r = 45, .g = 110, .b = 210, .a = 255 } else .{ .r = 195, .g = 55, .b = 55, .a = 255 });
                    rl.drawRectangleLines(px, py, 35, 14, if (idx == 0) .gold else .light_gray);
                    const nm = u.name();
                    ui_ctx.text(nm[0..@min(nm.len, 5)], px + 2, py + 1, 9, .ray_white);
                }
            }
            ui_ctx.window(12, 278, 616, 52);
            ui_ctx.text(s2_war.summary(), 24, 296, 15, .ray_white);
            ui_ctx.window(12, 336, 616, 132);
            const cmds = [_][]const u8{ "Advance", "Hold", "Charge", "Retreat" };
            for (cmds, 0..) |lbl, idx| {
                const sel = s2_war.command_index == idx;
                const row_y = 348 + @as(i32, @intCast(idx)) * 28;
                if (sel) ui_ctx.selection(22, row_y - 4, 210, 24);
                ui_ctx.numberText("{s}{s}", .{ if (sel) "> " else "  ", lbl }, 30, row_y, 16, if (sel) .gold else .ray_white);
            }
            return;
        }
        if (pg.state.active_war) |*aw| {
            if (self.war_platform != null and self.war_view_model != null) {
                rl.drawTexturePro(self.war_canvas.texture, .{ .x = 0, .y = 0, .width = @floatFromInt(war_view.width), .height = -@as(f32, @floatFromInt(war_view.height)) }, .{ .x = 0, .y = 0, .width = 640, .height = 480 }, .{ .x = 0, .y = 0 }, 0, .white);
            } else {
                ui_ctx.panel(48, 120, 544, 180);
                ui_ctx.numberText("S1 War: {s}", .{aw.session.engine.scenario.id}, 72, 160, 20, .gold);
            }
            return;
        }
    }

    pub fn drawDestination(self: *const SandboxRenderer, pg: *const playground.Playground, dst: gui.Rect) void {
        _ = pg;
        rl.drawRectangle(dst.x, dst.y, dst.w, dst.h, .black);
        rl.drawTexturePro(self.canvas.texture, .{ .x = 0, .y = 0, .width = 640, .height = -480 }, dst.toRl(), .{ .x = 0, .y = 0 }, 0, .white);
    }
};
