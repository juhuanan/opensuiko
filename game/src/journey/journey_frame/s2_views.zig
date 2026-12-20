//! Suikoden II specialized overlays & mode views (8 minigames, HQ naming/teleport,
//! tactical grid war map, and illustrated 108-Star epilogue).
const std = @import("std");
const rl = @import("raylib");
const field = @import("field");
const ui = @import("ui");
const journey = @import("journey");
const endings = @import("endings");
const resources_mod = @import("resources.zig");

pub fn findPortraitRect(rooms: anytype, prefix: []const u8) ?field.Rect {
    const rb = rooms orelse return null;
    for (rb.bindings) |binding| {
        for (binding.dialogue.images) |image| {
            if (std.mem.startsWith(u8, image.id, prefix)) return image.atlas_rect;
        }
    }
    return null;
}

pub fn findS2PortraitRect(state: *const journey.State, fighter_name: []const u8, is_player: bool) ?field.Rect {
    const vm = &(state.s2_vm orelse return null);
    for (vm.actors) |actor| {
        if (actor.present and actor.portrait != null) {
            if (std.ascii.eqlIgnoreCase(actor.name, fighter_name)) return actor.portrait;
            if (is_player and actor.char_id == 1) return actor.portrait;
        }
    }
    for (vm.packet.rooms) |room| {
        for (room.actors) |actor| {
            if (actor.portrait) |rect| {
                if (std.ascii.eqlIgnoreCase(actor.name, fighter_name)) return rect;
                if (is_player and actor.char_id == 1) return rect;
            }
        }
    }
    return null;
}

pub fn drawS2MinigameOverlay(context: *const ui.Context, session: *const journey.s2_minigames.Session) void {
    const mg = journey.s2_minigames;
    context.window(28, 28, 584, 424);
    context.text(session.title(), 48, 44, 22, .gold);
    context.numberText("Score: {d}", .{session.score}, 468, 48, 17, .sky_blue);

    // Visual stage viewport (x=48..592, y=80..326)
    const sx: i32 = 48;
    const sy: i32 = 80;
    const sw: i32 = 544;
    const sh: i32 = 246;
    rl.drawRectangle(sx, sy, sw, sh, .{ .r = 16, .g = 24, .b = 40, .a = 255 });
    rl.drawRectangleLines(sx, sy, sw, sh, .{ .r = 168, .g = 140, .b = 76, .a = 220 });

    switch (session.kind) {
        .cook_off => {
            // Kitchen hall & 4 judge podiums with taste preferences + scorecards
            rl.drawRectangleGradientV(sx + 1, sy + 1, sw - 2, 86, .{ .r = 64, .g = 38, .b = 24, .a = 255 }, .{ .r = 40, .g = 24, .b = 18, .a = 255 });
            for (mg.cook_judges, 0..) |j, ji| {
                const jx = sx + 14 + @as(i32, @intCast(ji)) * 132;
                rl.drawRectangle(jx, sy + 10, 120, 68, .{ .r = 26, .g = 34, .b = 58, .a = 240 });
                rl.drawRectangleLines(jx, sy + 10, 120, 68, .gold);
                context.text(j.name, jx + 8, sy + 16, 13, .gold);
                context.text(j.taste_label, jx + 8, sy + 34, 10, .light_gray);
                if (session.phase == .result) {
                    context.numberText("Score: {d}/15", .{session.judge_scores[ji]}, jx + 8, sy + 54, 12, .sky_blue);
                }
            }
            const course_lbl: []const u8 = switch (session.stage) {
                0 => "Course 1/3: Appetizer",
                1 => "Course 2/3: Main Dish",
                else => "Course 3/3: Dessert",
            };
            context.text(course_lbl, sx + 16, sy + 96, 15, .gold);
            const list = session.currentCookList();
            for (list, 0..) |dish, di| {
                const col: i32 = @intCast(di / 4);
                const row: i32 = @intCast(di % 4);
                const dx = sx + 18 + col * 260;
                const dy = sy + 122 + row * 24;
                const sel = (session.cursor % list.len) == di and session.phase == .active;
                if (sel) rl.drawRectangle(dx - 4, dy - 2, 246, 20, .{ .r = 48, .g = 72, .b = 124, .a = 200 });
                context.numberText("{s}{s}", .{ if (sel) "> " else "  ", dish.name }, dx, dy, 13, if (sel) .gold else .ray_white);
            }
            context.numberText("Seasoning (Left/Right): < {s} >", .{mg.seasonings[session.seasoning_cursor % 4]}, sx + 16, sy + 222, 13, .sky_blue);
        },
        .fishing => {
            // River water + shore + animated bobber + progress & tension meters
            rl.drawRectangleGradientV(sx + 1, sy + 1, sw - 2, 70, .{ .r = 66, .g = 112, .b = 176, .a = 255 }, .{ .r = 128, .g = 174, .b = 212, .a = 255 });
            rl.drawRectangleGradientV(sx + 1, sy + 71, sw - 2, sh - 72, .{ .r = 22, .g = 86, .b = 148, .a = 255 }, .{ .r = 12, .g = 42, .b = 88, .a = 255 });
            const bob_x = sx + 272;
            const bob_y: i32 = sy + 132 + (if (session.fish_stage == .biting) @as(i32, 12) else @as(i32, @intCast((session.ticks / 10) % 4)));
            rl.drawLine(sx + 60, sy + 54, bob_x, bob_y, .light_gray);
            rl.drawCircle(bob_x, bob_y, 7, if (session.fish_stage == .biting) .red else .orange);
            if (session.fish_stage == .biting or session.fish_stage == .reeling) {
                rl.drawCircleLines(bob_x, bob_y, 16 + @as(f32, @floatFromInt(session.ticks % 16)), .sky_blue);
            }
            // Catch Progress & Line Tension bars
            context.text("Reel Progress", sx + 20, sy + 186, 12, .ray_white);
            rl.drawRectangle(sx + 120, sy + 186, 200, 14, .dark_gray);
            rl.drawRectangle(sx + 120, sy + 186, @as(i32, @min(session.fish_progress, 100)) * 2, 14, .sky_blue);
            context.text("Line Tension", sx + 20, sy + 210, 12, .ray_white);
            rl.drawRectangle(sx + 120, sy + 210, 200, 14, .dark_gray);
            rl.drawRectangle(sx + 120, sy + 210, @as(i32, @min(session.fish_tension, 100)) * 2, 14, if (session.fish_tension > 70) .red else .orange);
        },
        .dance => {
            // Theater spotlight stage + visual directional prompt track
            rl.drawRectangleGradientV(sx + 1, sy + 1, sw - 2, sh - 2, .{ .r = 46, .g = 22, .b = 64, .a = 255 }, .{ .r = 18, .g = 12, .b = 30, .a = 255 });
            rl.drawEllipse(sx + 272, sy + 190, 180, 32, .{ .r = 212, .g = 175, .b = 76, .a = 64 });
            context.numberText("Stage {d} / 3", .{@min(session.stage + 1, 3)}, sx + 224, sy + 18, 18, .gold);
            const total: usize = @max(@as(usize, 1), session.dance_len);
            const step_w: i32 = 60;
            const start_x: i32 = sx + @divTrunc(sw - @as(i32, @intCast(total)) * step_w, 2);
            for (0..total) |i| {
                const bx = start_x + @as(i32, @intCast(i)) * step_w;
                const by = sy + 92;
                const done = i < session.dance_pos;
                const current = i == session.dance_pos and session.phase == .active;
                const bg: rl.Color = if (done) .{ .r = 36, .g = 132, .b = 76, .a = 255 } else if (current) .{ .r = 196, .g = 152, .b = 36, .a = 255 } else .{ .r = 42, .g = 48, .b = 72, .a = 255 };
                rl.drawRectangle(bx, by, 50, 50, bg);
                rl.drawRectangleLines(bx, by, 50, 50, if (current) .ray_white else .gold);
                const glyph: []const u8 = switch (session.dance_seq[i]) {
                    .up => "UP",
                    .down => "DN",
                    .left => "LT",
                    .right => "RT",
                };
                context.text(glyph, bx + 13, by + 17, 16, .ray_white);
            }
        },
        .whack_a_mole => {
            // 4-hole dirt meadow + active mole + countdown timer bar
            rl.drawRectangle(sx + 1, sy + 1, sw - 2, sh - 2, .{ .r = 42, .g = 76, .b = 42, .a = 255 });
            const holes = [4]struct { x: i32, y: i32, lbl: []const u8 }{
                .{ .x = sx + 272, .y = sy + 64, .lbl = "UP" },
                .{ .x = sx + 272, .y = sy + 176, .lbl = "DOWN" },
                .{ .x = sx + 148, .y = sy + 120, .lbl = "LEFT" },
                .{ .x = sx + 396, .y = sy + 120, .lbl = "RIGHT" },
            };
            for (holes, 0..) |h, hi| {
                rl.drawEllipse(h.x, h.y, 44, 20, .{ .r = 34, .g = 24, .b = 18, .a = 255 });
                if (session.phase == .active and session.mole_hole == hi) {
                    rl.drawCircle(h.x, h.y - 12, 18, .{ .r = 166, .g = 112, .b = 64, .a = 255 });
                    rl.drawCircle(h.x - 5, h.y - 16, 2, .black);
                    rl.drawCircle(h.x + 5, h.y - 16, 2, .black);
                    rl.drawCircle(h.x, h.y - 10, 4, .orange);
                }
                context.text(h.lbl, h.x - 18, h.y + 22, 11, .gold);
            }
            const t_w: i32 = @intCast(@divTrunc(@as(u32, session.mole_remaining_ticks) * 480, 360));
            rl.drawRectangle(sx + 32, sy + 224, 480, 10, .dark_gray);
            rl.drawRectangle(sx + 32, sy + 224, t_w, 10, .gold);
        },
        .rope_climb => {
            // Twin climbing ropes + golden summit bell + climbers
            rl.drawRectangleGradientV(sx + 1, sy + 1, sw - 2, sh - 2, .{ .r = 26, .g = 46, .b = 84, .a = 255 }, .{ .r = 44, .g = 34, .b = 28, .a = 255 });
            rl.drawRectangle(sx + 130, sy + 18, 284, 14, .{ .r = 128, .g = 96, .b = 48, .a = 255 });
            rl.drawCircle(sx + 272, sy + 24, 10, .gold);
            const rx_hero = sx + 196;
            const rx_rival = sx + 348;
            rl.drawRectangle(rx_hero - 2, sy + 32, 5, 196, .{ .r = 196, .g = 166, .b = 108, .a = 255 });
            rl.drawRectangle(rx_rival - 2, sy + 32, 5, 196, .{ .r = 196, .g = 166, .b = 108, .a = 255 });
            const hy = sy + 216 - @divTrunc(@as(i32, @min(session.climb_height, 100)) * 176, 100);
            const ry = sy + 216 - @divTrunc(@as(i32, @min(session.rival_height, 100)) * 176, 100);
            rl.drawCircle(rx_hero, hy, 12, .sky_blue);
            context.text("YOU", rx_hero - 14, hy - 26, 11, .gold);
            rl.drawCircle(rx_rival, ry, 12, .orange);
            context.text("RIVAL", rx_rival - 18, ry - 26, 11, .orange);
        },
        .chinchirorin => {
            // Wooden dice bowl + 3 player dice vs 3 banker dice
            rl.drawEllipse(sx + 272, sy + 124, 170, 88, .{ .r = 96, .g = 58, .b = 30, .a = 255 });
            rl.drawEllipseLines(sx + 272, sy + 124, 170, 88, .gold);
            context.numberText("Wager: {d} potch", .{session.dice_wager}, sx + 20, sy + 14, 15, .gold);
            for (0..3) |di| {
                const px = sx + 178 + @as(i32, @intCast(di)) * 72;
                rl.drawRectangle(px, sy + 72, 44, 44, .ray_white);
                rl.drawRectangleLines(px, sy + 72, 44, 44, .black);
                context.numberText("{d}", .{session.dice_player[di]}, px + 16, sy + 84, 20, .black);

                rl.drawRectangle(px, sy + 136, 44, 44, .{ .r = 240, .g = 212, .b = 176, .a = 255 });
                rl.drawRectangleLines(px, sy + 136, 44, 44, .black);
                context.numberText("{d}", .{session.dice_banker[di]}, px + 16, sy + 148, 20, .red);
            }
            context.text("YOU", sx + 122, sy + 88, 13, .sky_blue);
            context.text("TAI HO", sx + 112, sy + 150, 13, .orange);
        },
        .trading_post => {
            context.numberText("Regional Market   Net Profit: {d} potch", .{session.trade_profit}, sx + 16, sy + 12, 15, .gold);
            for (mg.trade_goods, 0..) |g, gi| {
                const ry = sy + 42 + @as(i32, @intCast(gi)) * 24;
                const sel = (session.cursor % mg.trade_goods.len) == gi;
                if (sel) rl.drawRectangle(sx + 10, ry - 2, sw - 20, 20, .{ .r = 46, .g = 68, .b = 116, .a = 200 });
                const price = session.trade_prices[gi];
                const col: rl.Color = if (price < g.base_price) .green else if (price > (g.base_price * 125) / 100) .gold else .ray_white;
                context.numberText("{s}{s}", .{ if (sel) "> " else "  ", g.name }, sx + 16, ry, 13, if (sel) .gold else .ray_white);
                context.numberText("{d} potch (base {d})", .{ price, g.base_price }, sx + 210, ry, 13, col);
                context.numberText("Held: {d}", .{session.trade_owned[gi]}, sx + 448, ry, 13, .sky_blue);
            }
        },
        .richmond_detective => {
            context.text("Richmond's Confidential Star Dossiers", sx + 16, sy + 12, 15, .gold);
            for (mg.richmond_cases, 0..) |c, ci| {
                const ry = sy + 44 + @as(i32, @intCast(ci)) * 28;
                const sel = (session.cursor % mg.richmond_cases.len) == ci;
                if (sel) rl.drawRectangle(sx + 10, ry - 2, sw - 20, 24, .{ .r = 46, .g = 68, .b = 116, .a = 200 });
                context.numberText("{s}{s}   ({d} potch)", .{ if (sel) "> " else "  ", c.star_name, c.cost }, sx + 16, ry + 2, 14, if (sel) .gold else .ray_white);
            }
        },
    }

    context.panel(48, 336, 544, 60);
    context.text(session.statusText(), 60, 350, 14, .ray_white);
    const hint: []const u8 = switch (session.phase) {
        .intro => "Confirm: Start   Cancel: Leave",
        .active => "Arrows/WASD + Confirm: Play   Cancel: Quit",
        .result => "Confirm / Cancel: Return to field",
    };
    context.text(hint, 60, 412, 14, .light_gray);
}

pub fn drawS2NamingOverlay(context: *const ui.Context, prompt: journey.S2NamingPrompt) void {
    context.panel(118, 128, 404, 172);
    context.text(prompt.promptTitle(), 146, 152, 22, .gold);
    context.panel(146, 194, 348, 40);
    context.numberText("{s}_", .{prompt.slice()}, 162, 204, 20, .ray_white);
    context.text("Type Name    Confirm: Accept    Cancel: Return", 146, 256, 15, .gold);
}

pub fn drawS2TeleportOverlay(context: *const ui.Context, menu: journey.S2TeleportMenu) void {
    const items = menu.items();
    const rows_per_page: usize = 9;
    const page: usize = menu.cursor / rows_per_page;
    const start: usize = page * rows_per_page;
    const end: usize = @min(start + rows_per_page, items.len);
    context.panel(98, 42, 444, 376);
    context.text("Viki Teleport", 126, 58, 23, .gold);
    if (items.len == 0) context.text("No destinations are available yet.", 126, 104, 17, .ray_white);
    for (items[start..end], start..) |dest, idx| {
        const row = idx - start;
        context.numberText("{s}{s}", .{ if (idx == menu.cursor) "> " else "  ", dest.label }, 126, 104 + @as(i32, @intCast(row)) * 28, 18, .ray_white);
    }
    context.text("Confirm: Warp    Cancel: Return", 126, 379, 16, .gold);
}

pub fn drawS2WarScene(context: *const ui.Context, session: *const journey.war.s2.Session) void {
    context.window(12, 6, 616, 38);
    const phase_tag: []const u8 = switch (session.phase) {
        .command => "Orders",
        .unit_select => "Select Unit",
        .unit_move => "Move Unit",
        .unit_action => "Unit Action",
        .result => "Result",
    };
    context.numberText("S2 Tactical War #{d}  Turn {d}  [{s}]  Allies {d} vs Enemies {d}", .{
        session.selector,
        session.turn,
        phase_tag,
        session.activeCount(0),
        session.activeCount(1),
    }, 22, 16, 14, .gold);

    context.window(12, 48, 616, 224);
    for (0..journey.war.s2.Session.grid_h) |gy| {
        for (0..journey.war.s2.Session.grid_w) |gx| {
            const tx = 30 + @as(i32, @intCast(gx)) * 38;
            const ty = 58 + @as(i32, @intCast(gy)) * 17;
            const ter = session.terrainAt(@intCast(gx), @intCast(gy));
            const base_col: rl.Color = switch (ter) {
                .plains => if (((gx + gy) & 1) == 0) .{ .r = 46, .g = 86, .b = 52, .a = 255 } else .{ .r = 52, .g = 92, .b = 58, .a = 255 },
                .forest => .{ .r = 22, .g = 62, .b = 34, .a = 255 },
                .hill => .{ .r = 112, .g = 92, .b = 56, .a = 255 },
                .fortress => .{ .r = 92, .g = 96, .b = 110, .a = 255 },
                .river => .{ .r = 32, .g = 76, .b = 138, .a = 255 },
                .bridge => .{ .r = 128, .g = 92, .b = 54, .a = 255 },
            };
            rl.drawRectangle(tx, ty, 37, 16, base_col);
            if (ter == .forest) {
                rl.drawCircle(tx + 10, ty + 8, 4, .{ .r = 14, .g = 46, .b = 22, .a = 255 });
                rl.drawCircle(tx + 26, ty + 7, 4, .{ .r = 16, .g = 50, .b = 24, .a = 255 });
            } else if (ter == .fortress) {
                rl.drawRectangleLines(tx + 3, ty + 2, 31, 12, .{ .r = 190, .g = 196, .b = 210, .a = 220 });
            }
            if (session.phase == .unit_move) {
                if (session.selected_unit) |sel_idx| {
                    if (session.canReachTile(sel_idx, @intCast(gx), @intCast(gy))) {
                        rl.drawRectangle(tx + 1, ty + 1, 35, 14, .{ .r = 65, .g = 175, .b = 255, .a = 105 });
                    }
                }
            }
            rl.drawRectangleLines(tx, ty, 37, 16, .{ .r = 40, .g = 68, .b = 48, .a = 190 });
        }
    }

    for (0..2) |side| {
        for (session.units[side], 0..) |u, idx| {
            if (!u.active) continue;
            const px = 31 + @min(@as(i32, 14), @as(i32, u.x)) * 38;
            const py = 59 + @min(@as(i32, 11), @as(i32, u.y)) * 17;
            const fill: rl.Color = if (side == 0)
                (if (u.acted) .{ .r = 46, .g = 68, .b = 110, .a = 255 } else .{ .r = 45, .g = 114, .b = 220, .a = 255 })
            else
                .{ .r = 195, .g = 55, .b = 55, .a = 255 };
            rl.drawRectangle(px, py, 35, 14, fill);
            const is_selected = side == 0 and session.selected_unit != null and session.selected_unit.? == idx;
            rl.drawRectangleLines(px, py, 35, 14, if (is_selected or idx == 0) .gold else .light_gray);
            const raw_name = u.name();
            const short_name = raw_name[0..@min(raw_name.len, 4)];
            context.numberText("{s}", .{short_name}, px + 2, py + 1, 9, .ray_white);
            const max_hp = @max(@as(i16, 1), u.max_hp);
            const bar_w: i32 = @intCast(@divTrunc(@max(@as(i32, 0), @as(i32, u.hp)) * 33, @as(i32, max_hp)));
            rl.drawRectangle(px + 1, py + 11, 33, 2, .dark_gray);
            rl.drawRectangle(px + 1, py + 11, bar_w, 2, if (side == 0) .sky_blue else .orange);
        }
    }

    // Golden tactical cursor reticle during grid selection/movement.
    if (session.phase == .unit_select or session.phase == .unit_move or session.phase == .unit_action) {
        const cx = 30 + @as(i32, session.cursor_x) * 38;
        const cy = 58 + @as(i32, session.cursor_y) * 17;
        rl.drawRectangleLines(cx - 1, cy - 1, 39, 18, .gold);
        rl.drawRectangleLines(cx, cy, 37, 16, .ray_white);
    }

    context.window(12, 278, 616, 52);
    context.text(session.summary(), 24, 296, 14, .ray_white);

    context.window(12, 336, 616, 132);
    if (session.phase == .unit_action) {
        const sel_u = if (session.selected_unit) |si| session.units[0][si] else journey.war.s2.Session.Unit{};
        const act_cmds = [_][]const u8{ "Attack", sel_u.skill.label(), "Hold (+3 DEF)", "End Phase" };
        for (act_cmds, 0..) |label, idx| {
            const selected = session.unit_action_index == idx;
            const row_y = 348 + @as(i32, @intCast(idx)) * 28;
            if (selected) context.selection(22, row_y - 4, 210, 24);
            context.numberText("{s}{s}", .{ if (selected) "> " else "  ", label }, 30, row_y, 15, if (selected) .gold else .ray_white);
        }
    } else {
        const cmds = [_][]const u8{ "Advance Army", "Tactical Grid", "War Skill Surge", "Retreat" };
        for (cmds, 0..) |label, idx| {
            const selected = session.phase == .command and session.command_index == idx;
            const row_y = 348 + @as(i32, @intCast(idx)) * 28;
            if (selected) context.selection(22, row_y - 4, 210, 24);
            context.numberText("{s}{s}", .{ if (selected) "> " else "  ", label }, 30, row_y, 15, if (selected) .gold else .ray_white);
        }
    }

    if (session.phase == .result) {
        const won = session.outcome == .side0_victory;
        context.panel(290, 364, 320, 64);
        context.text(if (won) "War Battle Victory!\nPress Z or Enter to continue." else "War Battle Defeat.\nPress Z or Enter to continue.", 306, 380, 15, .gold);
    } else {
        context.panel(244, 344, 372, 116);
        const hovered_ter = session.terrainAt(session.cursor_x, session.cursor_y);
        context.numberText("Tile ({d},{d}): {s}", .{ session.cursor_x, session.cursor_y, hovered_ter.label() }, 254, 350, 12, .gold);
        if (session.unitAt(0, session.cursor_x, session.cursor_y)) |ai| {
            const u = session.units[0][ai];
            context.numberText("Allied {s} [{s}] HP {d}/{d} ATK {d} DEF {d}", .{ u.name(), u.unit_class.shortTag(), u.hp, u.max_hp, u.attack, u.defense }, 254, 372, 12, .sky_blue);
            context.numberText("Skill: {s} ({d} left)  MV:{d} RNG:{d}", .{ u.skill.label(), u.skill_uses, u.unit_class.moveRange(), u.unit_class.attackRange() }, 254, 392, 12, .ray_white);
        } else if (session.unitAt(1, session.cursor_x, session.cursor_y)) |ei| {
            const u = session.units[1][ei];
            context.numberText("Enemy {s} [{s}] HP {d}/{d} ATK {d} DEF {d}", .{ u.name(), u.unit_class.shortTag(), u.hp, u.max_hp, u.attack, u.defense }, 254, 372, 12, .orange);
            context.numberText("MV:{d} RNG:{d}  Skill: {s}", .{ u.unit_class.moveRange(), u.unit_class.attackRange(), u.skill.label() }, 254, 392, 12, .ray_white);
        } else {
            context.text("Left/Right: Grid   Z/Enter: Command   X: Back", 254, 374, 12, .light_gray);
            var a_row: usize = 0;
            for (session.units[0]) |u| {
                if (!u.active or a_row >= 3) continue;
                const ry: i32 = 396 + @as(i32, @intCast(a_row)) * 18;
                context.numberText("{s}[{s}] {d}/{d}", .{ u.name()[0..@min(u.name().len, 7)], u.unit_class.shortTag(), u.hp, u.max_hp }, 254, ry, 11, .sky_blue);
                a_row += 1;
            }
            var e_row: usize = 0;
            for (session.units[1]) |u| {
                if (!u.active or e_row >= 3) continue;
                const ry: i32 = 396 + @as(i32, @intCast(e_row)) * 18;
                context.numberText("{s}[{s}] {d}/{d}", .{ u.name()[0..@min(u.name().len, 7)], u.unit_class.shortTag(), u.hp, u.max_hp }, 440, ry, 11, .orange);
                e_row += 1;
            }
        }
    }
}

pub fn drawEndingScene(context: *const ui.Context, state: *const journey.State, res: *resources_mod.Resources) void {
    const active = &(state.active_ending orelse return);
    const asset = active.parsed.value;
    const total_phases = asset.bounded_ending.main_ending_phases;

    // Starlit twilight backdrop across the full 640x480 stage.
    rl.drawRectangleGradientV(0, 0, 640, 480, .{ .r = 10, .g = 16, .b = 38, .a = 255 }, .{ .r = 42, .g = 24, .b = 54, .a = 255 });
    for (0..36) |si| {
        const sx: i32 = @intCast((si * 97 + 19) % 624 + 8);
        const sy: i32 = @intCast((si * 53 + 11) % 440 + 16);
        const twinkle: u8 = if (((state.elapsed_ticks / 12) + si) % 3 == 0) 245 else 130;
        rl.drawCircle(sx, sy, if ((si % 5) == 0) 2 else 1, .{ .r = 255, .g = 238, .b = 186, .a = twinkle });
    }

    context.window(12, 10, 616, 72);
    const title_str: []const u8 = if (state.data.isSuikoden2()) "Suikoden II - 108 Stars Epilogue" else "Suikoden - 108 Stars Epilogue";
    context.numberText("{s} ({s})", .{ title_str, if (active.phase_index < total_phases) "Finale" else "Epilogue Roll" }, 26, 20, 18, .gold);
    const alive_count = active.census.recruited + active.census.recruited_alternate;
    const lost_count = active.census.lost + active.census.lost_alternate;
    context.numberText("Stars Gathered: {d}/108   Fallen: {d}   Unrecruited: {d}", .{ alive_count, lost_count, active.census.absent }, 26, 46, 13, .sky_blue);
    // 108-Star Destiny progress gauge
    const gauge_w: i32 = @intCast(@min(@as(usize, 180), (alive_count * 180) / 108));
    rl.drawRectangle(430, 48, 180, 10, .dark_gray);
    rl.drawRectangle(430, 48, gauge_w, 10, if (alive_count >= 108) .gold else .sky_blue);

    if (active.phase_index < total_phases) {
        context.window(24, 94, 592, 304);
        context.numberText("Finale Scene {d} of {d}", .{ active.phase_index + 1, total_phases }, 44, 112, 17, .gold);
        context.multilineText(asset.bounded_ending.text, 44, 152, 24, 16, .ray_white);
        context.text("Thank you for playing OpenSuiko.", 44, 344, 15, .sky_blue);
        context.text("Press Z / Enter to advance to the 108 Stars Epilogue.", 44, 418, 15, .gold);
    } else {
        context.window(24, 94, 592, 312);
        const start: usize = active.entry_cursor;
        const end = @min(start + 4, asset.entries.len);
        for (asset.entries[start..end], 0..) |entry, row| {
            const result = endings.plan(asset, start + row, &active.recruit_flags) catch null;
            const status_label: []const u8 = if (result) |r| switch (r.variant) {
                .recruited => "Joined the Liberation",
                .recruited_alternate => "Joined (Special Fate)",
                .lost => "Fallen in Battle",
                .lost_alternate => "Fallen (Special Fate)",
                .absent => "Never Met",
            } else "Unknown";
            const badge_col: rl.Color = if (result) |r| switch (r.variant) {
                .recruited, .recruited_alternate => .gold,
                .lost, .lost_alternate => .orange,
                .absent => .light_gray,
            } else .light_gray;

            const card_y: i32 = 104 + @as(i32, @intCast(row)) * 72;
            rl.drawRectangle(36, card_y, 568, 64, .{ .r = 18, .g = 26, .b = 48, .a = 220 });
            rl.drawRectangleLines(36, card_y, 568, 64, .{ .r = 132, .g = 112, .b = 68, .a = 200 });

            // Portrait frame sampled from the package atlas when available
            const p_rect: ?field.Rect = if (state.data.isSuikoden2())
                findS2PortraitRect(state, entry.display_name, entry.character_id == 1)
            else
                findPortraitRect(state.room_battles, entry.member_id);
            rl.drawRectangle(44, card_y + 4, 56, 56, .{ .r = 10, .g = 14, .b = 26, .a = 255 });
            if (p_rect) |rect| {
                rl.drawTexturePro(res.atlas, .{ .x = @floatFromInt(rect.x), .y = @floatFromInt(rect.y), .width = @floatFromInt(rect.w), .height = @floatFromInt(rect.h) }, .{ .x = 44, .y = @floatFromInt(card_y + 4), .width = 56, .height = 56 }, .{ .x = 0, .y = 0 }, 0, .white);
            } else {
                context.numberText("#{d}", .{start + row + 1}, 56, card_y + 22, 16, badge_col);
            }
            rl.drawRectangleLines(44, card_y + 4, 56, 56, badge_col);

            context.numberText("Star #{d}: {s}", .{ start + row + 1, entry.display_name }, 114, card_y + 12, 17, .ray_white);
            context.text(status_label, 114, card_y + 38, 14, badge_col);
        }
        context.text("Up/Down: Browse 108 Stars Epilogue   |   Z/Enter: Finish & Unlock Gallery", 28, 422, 14, .gold);
    }
}
