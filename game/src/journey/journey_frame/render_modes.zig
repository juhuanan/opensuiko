//! Per-mode scene renderers (duel, battle, dice, teleport, party selection, crossings, wipe) for `journey_frame`.
const std = @import("std");
const rl = @import("raylib");
const field = @import("field");
const boot = @import("journey_boot");
const views = @import("platform_views");
const battle_view = views.battle_trial_view;
const side_game_view = views.side_game_view;
const battle_entrance = @import("battle").entrance;
const ui = @import("ui");
const journey = @import("journey");
const duel_presentation = @import("journey_content").duel_presentation;
const dice_view = @import("dice_view");
const world_view = @import("world_view");
const world = @import("world");
const resources_mod = @import("resources.zig");
const s2_views = @import("s2_views.zig");
const render_mod = @import("render.zig");

const findPortraitRect = s2_views.findPortraitRect;
const findS2PortraitRect = s2_views.findS2PortraitRect;

fn drawDuelFighterCard(
    context: *const ui.Context,
    x: i32,
    y: i32,
    w: i32,
    h: i32,
    name: []const u8,
    fighter: journey.duel.FighterState,
    atlas: rl.Texture2D,
    portrait_rect: ?field.Rect,
    is_player: bool,
) void {
    context.window(x, y, w, h);
    const frame_x = x + 12;
    const frame_y = y + 12;
    ui.framedRect(frame_x - 1, frame_y - 1, 130, 130, .{ .r = 16, .g = 22, .b = 36, .a = 255 }, if (is_player) .gold else .{ .r = 210, .g = 90, .b = 90, .a = 255 });
    if (portrait_rect) |rect| {
        rl.drawTexturePro(
            atlas,
            .{ .x = @floatFromInt(rect.x), .y = @floatFromInt(rect.y), .width = @floatFromInt(rect.w), .height = @floatFromInt(rect.h) },
            .{ .x = @floatFromInt(frame_x), .y = @floatFromInt(frame_y), .width = 128, .height = 128 },
            .{ .x = 0, .y = 0 },
            0,
            .white,
        );
    }
    const info_x = frame_x + 140;
    context.text(name, info_x, y + 16, 17, if (is_player) .gold else .ray_white);
    context.text(if (is_player) "Ally" else "Challenger", info_x, y + 38, 12, .light_gray);
    drawDuelHealth(info_x, y + 66, 138, fighter);
    context.numberText("HP {d}/{d}", .{ fighter.hp, fighter.maximum_hp }, info_x, y + 88, 15, .ray_white);
    context.numberText("ATK {d}  DEF {d}", .{ fighter.attack, fighter.defense }, info_x, y + 114, 13, .light_gray);
}

fn drawDuelHealth(bar_x: i32, bar_y: i32, bar_w: i32, fighter: journey.duel.FighterState) void {
    drawDuelHealthFill(bar_x, bar_y, bar_w, 14, fighter);
    rl.drawRectangleLines(bar_x, bar_y, bar_w, 14, .light_gray);
}

fn drawDuelHealthFill(bar_x: i32, bar_y: i32, bar_w: i32, bar_h: i32, fighter: journey.duel.FighterState) void {
    rl.drawRectangle(bar_x, bar_y, bar_w, bar_h, .{ .r = 35, .g = 18, .b = 22, .a = 255 });
    const clamped_hp = @max(@as(i32, 0), @min(fighter.hp, fighter.maximum_hp));
    const fill_w: i32 = if (fighter.maximum_hp > 0) @intCast(@divTrunc(@as(i64, clamped_hp) * bar_w, fighter.maximum_hp)) else 0;
    const fill_color: rl.Color = if (clamped_hp * 4 <= fighter.maximum_hp)
        .{ .r = 220, .g = 60, .b = 60, .a = 255 }
    else if (clamped_hp * 2 <= fighter.maximum_hp)
        .{ .r = 230, .g = 190, .b = 50, .a = 255 }
    else
        .{ .r = 65, .g = 200, .b = 95, .a = 255 };
    if (fill_w > 0) rl.drawRectangle(bar_x, bar_y, fill_w, bar_h, fill_color);
}

fn drawDuelStage(context: *const ui.Context, scene: duel_presentation.Scene, atlas: rl.Texture2D, duel_state: journey.duel.State, elapsed: u64) void {
    if (scene.backdrop) |backdrop| {
        rl.drawTexturePro(atlas, .{
            .x = @floatFromInt(backdrop.x),
            .y = @floatFromInt(backdrop.y),
            .width = @floatFromInt(backdrop.w),
            .height = @floatFromInt(backdrop.h),
        }, .{ .x = 12, .y = 48, .width = duel_presentation.width, .height = duel_presentation.height }, .{ .x = 0, .y = 0 }, 0, .white);
    } else {
        context.window(12, 48, duel_presentation.width, duel_presentation.height);
    }
    for ([_]journey.duel.Side{ .player, .opponent }) |side| {
        const frame = scene.frame(duel_state, side, elapsed);
        if (!frame.visible) continue;
        const rect = frame.rect;
        const hit_flash = if (duel_state.last_hit) |hit| hit.target == side and hit.damage > 0 else false;
        rl.drawTexturePro(atlas, .{
            .x = @floatFromInt(rect.x),
            .y = @floatFromInt(rect.y),
            .width = @floatFromInt(if (frame.mirror) -rect.w else rect.w),
            .height = @floatFromInt(rect.h),
        }, .{
            .x = @floatFromInt(12 + frame.x),
            .y = @floatFromInt(48 + frame.y),
            .width = @floatFromInt(rect.w),
            .height = @floatFromInt(rect.h),
        }, .{ .x = 0, .y = 0 }, 0, if (frame.flash or hit_flash) .red else .white);
    }
    for (duel_state.fighters, duel_state.duel.fighters, [_]i32{ 24, 480 }, 0..) |fighter, profile, x, side| {
        context.panel(x - 4, 52, 139, if (scene.gauges != null) 53 else 39);
        context.text(profile.name, x, 55, 14, .ray_white);
        if (scene.gauges) |gauges| {
            const gauge = gauges[side];
            const y = 70;
            // The two orientations have the same opening with different left margins.
            drawDuelHealthFill(x + (if (side == 0) @as(i32, 4) else 9), y + 21, 115, 6, fighter);
            rl.drawTextureRec(atlas, .{
                .x = @floatFromInt(gauge.x),
                .y = @floatFromInt(gauge.y),
                .width = @floatFromInt(gauge.w),
                .height = @floatFromInt(gauge.h),
            }, .{ .x = @floatFromInt(x), .y = y }, .white);
        } else {
            drawDuelHealth(x, 74, 130, fighter);
        }
    }
}

pub fn drawDiceScene(context: *const ui.Context, boot_state: *const boot.Boot, state: *const journey.State, active: anytype, res: *resources_mod.Resources) !void {
    if (journey.dice.usesModel(state)) {
        const model = boot_state.bundle.dice_model.?.*;
        if (active.cursor) |cursor| dice_view.drawCursor(model, cursor);
        if (active.frame) |frame| dice_view.draw(model, frame.poses, res.dice_atlas.?);
        if (active.hud != null) dice_view.drawPortraits(model, res.dice_portraits.?);
        try dice_view.compose(active, model, context.source.?.font.*, res.scripted_dialogue.?);
        render_mod.drawDialogue(res.scripted_dialogue.?, res.atlas, res.field_font, 2, 0);
    } else side_game_view.drawDice(context, state);
}

pub fn drawTeleportOverlay(context: *const ui.Context, session: anytype) void {
    const catalogue = journey.travel.teleport.catalogue;
    var buffer: [catalogue.max_destinations]u8 = undefined;
    const destinations = session.eligible(&buffer);
    const start = @as(usize, session.state.page) * catalogue.rows_per_page;
    context.panel(98, 42, 444, 376);
    context.text("Travel to a destination", 126, 58, 23, .gold);
    if (destinations.len == 0) context.text("No destinations are available yet.", 126, 104, 17, .ray_white);
    for (destinations[start..@min(start + catalogue.rows_per_page, destinations.len)], 0..) |index, row| {
        context.numberText("{s}{s}", .{ if (row == session.state.row) "> " else "  ", session.viki.destinations[index].name }, 126, 104 + @as(i32, @intCast(row)) * 28, 18, .ray_white);
    }
    context.text(if (destinations.len > catalogue.rows_per_page) "Left/Right: Page    Cancel: Return" else "Cancel: Return", 126, 379, 16, .gold);
}

pub fn drawPartySelectionScene(context: *const ui.Context, state: *const journey.State, active: anytype, res: *resources_mod.Resources) !void {
    res.party_background.?.draw(active.menu.fade);
    var projection: journey.party_selection.View = .{};
    const roster_view = try projection.read(state);
    const hero_name = for (state.combat.progress.party.items()) |member| {
        if (std.mem.eql(u8, member.id, "hero")) break member.name;
    } else return error.MissingSelectorName;
    var details: ?journey.party_selection.selector.Details = null;
    var portrait: ?field.Rect = null;
    if (active.windows.window(.details)) |window| if (window.phase == .open) {
        var buffer: [journey.party_selection.selector.max_roster][]const u8 = undefined;
        const candidates = active.menu.list(roster_view, &buffer);
        if (candidates.len != 0) {
            if (active.menu.cursor >= candidates.len) return error.StaleSelectorRoster;
            details = try journey.party_selection.inspect(state, candidates[active.menu.cursor]);
            if (journey.party_selector_view.portraitVisible(active.menu, roster_view)) {
                portrait = try journey.party_selector_view.portraitRect(state.room_battles.?.bindings, candidates[active.menu.cursor], active.menu.action);
            }
        }
    };
    try journey.party_selector_view.compose(active.menu, active.windows, roster_view, .{ .characters = state.party_catalog.?.characters, .hero = hero_name, .profiles = state.combat.content.party, .details = details, .portrait = portrait }, context.source.?.font.*, res.scripted_dialogue.?);
    render_mod.drawDialogue(res.scripted_dialogue.?, res.atlas, res.field_font, 2, 0);
}

pub fn drawCrossingScene(boot_state: *const boot.Boot, res: *resources_mod.Resources, motion: world.State) !void {
    var list: world_view.List = .{};
    try world_view.compose(boot_state.bundle.crossing_art.?.*, motion, res.crossing_view.?, &list);
    for (list.sprites[0..list.length]) |sprite| {
        const rect = sprite.rect;
        rl.drawTexturePro(res.crossing_atlas.?, .{ .x = @floatFromInt(rect.x), .y = @floatFromInt(rect.y), .width = @floatFromInt(rect.w), .height = @floatFromInt(rect.h) }, .{
            .x = @floatFromInt(sprite.x * 2),
            .y = @floatFromInt(sprite.y * 2),
            .width = @floatFromInt(rect.w * 2),
            .height = @floatFromInt(rect.h * 2),
        }, .{ .x = 0, .y = 0 }, 0, .white);
    }
}

pub fn drawDuelScene(self: *render_mod.Presentation, context: *const ui.Context, boot_state: *const boot.Boot, state: *const journey.State, res: *resources_mod.Resources) void {
    const active = &(state.active_duel orelse return);
    const left_name = active.state.fighterName(0);
    const right_name = active.state.fighterName(1);
    context.window(12, 6, 616, 38);
    context.numberText("{s} vs {s}   Round {d}", .{
        left_name,
        right_name,
        active.state.round,
    }, 24, 16, 16, .gold);
    const duel_scene = if (res.duel_atlas != null and boot_state.bundle.duel_art != null)
        boot_state.bundle.duel_art.?.scene(active.state.duel.id)
    else
        null;
    if (duel_scene) |scene| {
        drawDuelStage(context, scene, res.duel_atlas.?, active.state, state.elapsed_ticks);
    } else if (active.state.s2_program != null) {
        if (res.s2_duel_sprites) |sheet| {
            // Dramatic sky + ground duel arena with real decoded CDROM/260_IKKI/IDAT_*.BIN fighter sprites.
            context.window(12, 48, 616, 154);
            rl.drawRectangleGradientV(16, 52, 608, 102, .{ .r = 28, .g = 44, .b = 84, .a = 255 }, .{ .r = 126, .g = 86, .b = 62, .a = 255 });
            rl.drawRectangle(16, 154, 608, 44, .{ .r = 56, .g = 50, .b = 44, .a = 255 });
            rl.drawLine(16, 154, 624, 154, .{ .r = 204, .g = 172, .b = 110, .a = 200 });

            const duel_col: usize = @as(usize, active.state.s2_program.?.selector) % 7;
            const cell_w: f32 = 96;
            const cell_h: f32 = 112;
            const lunge: f32 = if (active.state.current_exchange != null) 34.0 else 0.0;
            const bob: f32 = @as(f32, @floatFromInt(@as(i32, @intCast((state.elapsed_ticks / 16) % 2)))) * 2.0;

            const left_src = rl.Rectangle{ .x = @as(f32, @floatFromInt(duel_col)) * cell_w, .y = 0, .width = cell_w, .height = cell_h };
            const right_src = rl.Rectangle{ .x = @as(f32, @floatFromInt(duel_col)) * cell_w, .y = cell_h, .width = -cell_w, .height = cell_h };
            rl.drawTexturePro(sheet, left_src, .{ .x = 132 + lunge, .y = 76 + bob, .width = 108, .height = 120 }, .{ .x = 0, .y = 0 }, 0, .white);
            rl.drawTexturePro(sheet, right_src, .{ .x = 400 - lunge, .y = 76 - bob, .width = 108, .height = 120 }, .{ .x = 0, .y = 0 }, 0, .white);

            // Fighter HP gauges
            for (0..2) |side| {
                const f = active.state.fighters[side];
                const gx: i32 = if (side == 0) 26 else 414;
                const nm = if (side == 0) left_name else right_name;
                context.text(nm, gx, 58, 14, if (side == 0) .gold else .ray_white);
                const max_hp = @max(f.maximum_hp, 1);
                const fill: i32 = @intCast(@divTrunc(@max(f.hp, 0) * 196, max_hp));
                rl.drawRectangle(gx, 76, 196, 10, .dark_gray);
                rl.drawRectangle(gx, 76, fill, 10, if (side == 0) .sky_blue else .orange);
                context.numberText("{d}/{d}", .{ @max(f.hp, 0), f.maximum_hp }, gx, 90, 12, .light_gray);
            }
        } else {
            if (!self.cached_duel_valid) {
                self.cached_duel_left = findS2PortraitRect(state, left_name, true);
                self.cached_duel_right = findS2PortraitRect(state, right_name, false);
                self.cached_duel_valid = true;
            }
            drawDuelFighterCard(context, 12, 48, 304, 154, left_name, active.state.fighters[0], res.atlas, self.cached_duel_left, true);
            drawDuelFighterCard(context, 324, 48, 304, 154, right_name, active.state.fighters[1], res.atlas, self.cached_duel_right, false);
        }
    } else {
        const left_prefix: []const u8 = if (std.mem.eql(u8, active.state.duel.id, "pahn_teo")) "portrait_006_pahn" else "portrait_008_hero";
        const right_prefix: []const u8 = if (std.mem.eql(u8, active.state.duel.id, "shu_kwanda")) "portrait_025_kwanda" else "portrait_110_teo";
        drawDuelFighterCard(context, 12, 48, 304, 154, left_name, active.state.fighters[0], res.atlas, findPortraitRect(state.room_battles, left_prefix), true);
        drawDuelFighterCard(context, 324, 48, 304, 154, right_name, active.state.fighters[1], res.atlas, findPortraitRect(state.room_battles, right_prefix), false);
    }
    context.window(12, 208, 616, 114);
    context.multilineText(context.label(.duel, active.state.cue(), active.state.cue()), 26, 224, 22, 16, .ray_white);
    if (active.state.last_hit) |hit| {
        const victim = if (hit.target == .player) left_name else right_name;
        context.numberText("{s} took {d} damage!", .{ victim, hit.damage }, 26, 274, 14, if (hit.target == .player) .orange else .sky_blue);
    }
    if (active.state.s2Objective()) |obj| {
        context.text(obj, 26, 296, 13, .gold);
    }
    context.window(12, 328, 616, 140);
    const labels = [_][]const u8{ "Attack", "Defend", "Desperate Attack" };
    for (labels, 0..) |label, idx| {
        const selected = @backingInt(active.state.selected) == idx;
        const row_y = 344 + @as(i32, @intCast(idx)) * 28;
        if (selected) context.selection(22, row_y - 4, 250, 24);
        context.numberText("{s}{s}", .{ if (selected) "> " else "  ", context.label(.duel, label, label) }, 30, row_y, 16, if (selected) .gold else .ray_white);
    }
    if (active.state.phase == .finished) {
        const won = (active.state.outcome orelse .defeat) == .victory;
        context.panel(300, 356, 312, 64);
        context.text(if (won) "Duel won!\nPress Z or Enter to continue." else "Duel lost!\nPress Z or Enter to continue.", 316, 372, 15, .gold);
    }
}

pub fn drawBattleScene(context: *const ui.Context, state: *const journey.State, res: *resources_mod.Resources) void {
    battle_view.draw(context, &state.combat, res.actors, res.floor, res.battle_ground, res.effect_atlas, &res.dynamic_effect);
    if (state.mode == .defeat and !state.combat.hasDepartureFlights()) {
        context.panel(72, 76, 496, 210);
        context.text("Party defeated", 94, 96, 26, .gold);
        if (state.defeatContinuesScene()) {
            context.text("Enter: continue", 94, 150, 20, .ray_white);
        } else if (state.defeatEndsRun()) {
            context.text("Enter: return to title", 94, 150, 20, .ray_white);
        } else {
            context.text("Enter: retry from before this encounter", 94, 150, 20, .ray_white);
            context.text("The retry restores all pre-battle party state.", 94, 195, 17, .light_gray);
            context.text("Close the window to leave without saving.", 94, 245, 17, .light_gray);
        }
    }
}

pub fn drawBattleWipe(field_texture: rl.Texture2D, radius: i32) void {
    const gl = rl.gl;
    gl.rlDisableBackfaceCulling();
    defer {
        gl.rlDrawRenderBatchActive();
        gl.rlEnableBackfaceCulling();
    }
    gl.rlSetTexture(field_texture.id);
    gl.rlBegin(4);
    gl.rlColor4ub(255, 255, 255, 255);
    var right = battle_entrance.spoke(battle_entrance.sector_count, radius);
    for (0..battle_entrance.sector_count) |offset| {
        const left = battle_entrance.spoke(battle_entrance.sector_count - 1 - offset, radius);
        const vertices = [4]battle_entrance.Point{ left.edge, right.edge, left.inner, right.inner };
        const texels = [4]battle_entrance.Point{ left.edge, right.edge, battle_entrance.center, battle_entrance.center };
        for ([_]usize{ 0, 1, 2, 1, 3, 2 }) |corner| {
            const texel = texels[corner];
            const vertex = vertices[corner];
            // The field render texture stores its first screen row at the top of the V range.
            gl.rlTexCoord2f(@as(f32, @floatFromInt(texel.x)) / 320, 1 - @as(f32, @floatFromInt(texel.y)) / 240);
            gl.rlVertex2f(@floatFromInt(2 * vertex.x), @floatFromInt(2 * vertex.y));
        }
        right = left;
    }
    gl.rlEnd();
    gl.rlSetTexture(0);
}
