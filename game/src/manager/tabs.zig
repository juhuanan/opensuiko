//! Inspector and Playground tab UI panels for `suikoden-manager`.
const std = @import("std");
const battle = @import("battle");
const bgr555 = @import("manager_bgr555");
const duel = @import("duel");
const field = @import("field");
const gui = @import("gui.zig");
const manager_state = @import("manager_state");
const playground = @import("manager_playground");
const rl = @import("raylib");

const AssetCategory = manager_state.AssetCategory;

pub fn drawMapsTab(self: anytype, area: gui.Rect) void {
    const left_w: i32 = 290;
    const right_w: i32 = 270;
    const left = gui.Rect{ .x = area.x, .y = area.y, .w = left_w, .h = area.h };
    const center = gui.Rect{ .x = area.x + left_w + 8, .y = area.y, .w = @max(200, area.w - left_w - right_w - 16), .h = area.h };
    const right = gui.Rect{ .x = center.x + center.w + 8, .y = area.y, .w = right_w, .h = area.h };

    gui.panel(left, gui.panel_bg);
    if (gui.textBox(.{ .x = left.x + 8, .y = left.y + 24, .w = left_w - 16, .h = 26 }, "Filter Rooms", &self.map_search, self.focused_input == .map_search)) {
        self.focused_input = .map_search;
    }

    const pg = self.pg orelse {
        gui.panel(center, gui.panel_bg);
        gui.drawTextSlice("Open a compiled Journey package (or inspect PNGs in Tab 3 for PSP S1).", center.x + 20, center.y + 24, 15, .light_gray);
        gui.panel(right, gui.panel_bg);
        return;
    };
    const rooms = pg.boot.bundle.package.rooms;

    // Collect matching room indices
    const frame_alloc = self.frame_arena.allocator();
    var matches: std.ArrayList(usize) = .empty;
    const needle = self.map_search.slice();
    for (rooms, 0..) |rm, ri| {
        if (manager_state.matchesFilter(rm.id, needle) or manager_state.matchesFilter(rm.title, needle)) {
            matches.append(frame_alloc, ri) catch break;
        }
    }

    const row_h: i32 = 24;
    const list_top = left.y + 58;
    const vis_rows: usize = @intCast(@max(@as(i32, 1), @divTrunc(left.h - 66, row_h)));
    const mp = rl.getMousePosition();
    if (left.contains(mp.x, mp.y)) {
        const wv = rl.getMouseWheelMove();
        if (wv != 0) self.map_scroll -= @intFromFloat(wv * 3.0);
    }
    gui.clampScroll(&self.map_scroll, vis_rows, matches.items.len);
    const start: usize = @intCast(self.map_scroll);
    const end = @min(matches.items.len, start + vis_rows);
    for (matches.items[start..end], start..) |ri, mi| {
        const rm = rooms[ri];
        const ry = list_top + @as(i32, @intCast(mi - start)) * row_h;
        const r = gui.Rect{ .x = left.x + 6, .y = ry, .w = left_w - 12, .h = row_h - 2 };
        const sel = self.map_selected == ri;
        if (gui.toggleButton(r, rm.id, sel)) {
            self.map_selected = ri;
            self.selected_npc = null;
        }
    }

    // Center viewport: pan & zoom room scenery + overlays
    gui.panel(center, .{ .r = 12, .g = 14, .b = 20, .a = 255 });
    if (self.map_selected >= rooms.len) self.map_selected = 0;
    if (rooms.len > 0) {
        const room = rooms[self.map_selected];
        if (center.contains(mp.x, mp.y)) {
            const wheel = rl.getMouseWheelMove();
            if (wheel != 0) {
                const factor: f32 = if (wheel > 0) 1.25 else 0.8;
                self.map_zoom = std.math.clamp(self.map_zoom * factor, 0.25, 8.0);
            }
            if (rl.isMouseButtonDown(.left) or rl.isMouseButtonDown(.middle)) {
                const delta = rl.getMouseDelta();
                self.map_pan_x += delta.x;
                self.map_pan_y += delta.y;
            }
        }

        const atlas_tex = self.ensureAtlasTex("atlas.png");
        const scene_tex = if (room.scenery_atlas) |rel| self.ensureSceneryTex(rel) else atlas_tex;

        rl.beginScissorMode(center.x + 2, center.y + 2, @max(1, center.w - 4), @max(1, center.h - 4));
        const ox: f32 = @as(f32, @floatFromInt(center.x)) + self.map_pan_x;
        const oy: f32 = @as(f32, @floatFromInt(center.y)) + self.map_pan_y;
        const rw_f: f32 = @as(f32, @floatFromInt(@max(@as(i32, 16), room.width))) * self.map_zoom;
        const rh_f: f32 = @as(f32, @floatFromInt(@max(@as(i32, 16), room.height))) * self.map_zoom;
        rl.drawRectangleLinesEx(.{ .x = ox, .y = oy, .width = rw_f, .height = rh_f }, 1.0, gui.border_col);

        if (scene_tex) |tex| {
            if (self.frame_arena.allocator().alloc(usize, room.draws.len)) |draw_indices| {
                for (draw_indices, 0..) |*slot, i| slot.* = i;
                std.mem.sort(usize, draw_indices, room.draws, struct {
                    fn less(draws: []const field.Draw, a: usize, b: usize) bool {
                        if (draws[a].depth == draws[b].depth) return a < b;
                        return draws[a].depth < draws[b].depth;
                    }
                }.less);
                for (draw_indices) |di| {
                    const d = room.draws[di];
                    const is_fg = d.depth > 16;
                    if (is_fg and !self.show_fg) continue;
                    if (!is_fg and !self.show_bg) continue;
                    const sampled = d.sample(self.anim_ticks);
                    rl.drawTexturePro(
                        tex,
                        .{ .x = @floatFromInt(sampled.rect.x), .y = @floatFromInt(sampled.rect.y), .width = @floatFromInt(sampled.rect.w), .height = @floatFromInt(sampled.rect.h) },
                        .{ .x = ox + @as(f32, @floatFromInt(sampled.x)) * self.map_zoom, .y = oy + @as(f32, @floatFromInt(sampled.y)) * self.map_zoom, .width = @as(f32, @floatFromInt(sampled.rect.w)) * self.map_zoom, .height = @as(f32, @floatFromInt(sampled.rect.h)) * self.map_zoom },
                        .{ .x = 0, .y = 0 },
                        0,
                        .white,
                    );
                }
            } else |_| {}
        }

        // Collision Grid (16px cells)
        if (self.show_collision) {
            var py: i32 = 0;
            while (py < room.height) : (py += 16) {
                var px: i32 = 0;
                while (px < room.width) : (px += 16) {
                    const sx = ox + @as(f32, @floatFromInt(px)) * self.map_zoom;
                    const sy = oy + @as(f32, @floatFromInt(py)) * self.map_zoom;
                    const ok = room.canStand(px, py);
                    if (!ok) {
                        rl.drawRectangle(@intFromFloat(sx), @intFromFloat(sy), @max(1, @as(i32, @intFromFloat(16.0 * self.map_zoom))), @max(1, @as(i32, @intFromFloat(16.0 * self.map_zoom))), .{ .r = 220, .g = 50, .b = 50, .a = 95 });
                    }
                }
            }
        }

        // Exits (clickable to warp!)
        if (self.show_exits) {
            for (room.exits) |ex| {
                const er = rl.Rectangle{
                    .x = ox + @as(f32, @floatFromInt(ex.x)) * self.map_zoom,
                    .y = oy + @as(f32, @floatFromInt(ex.y)) * self.map_zoom,
                    .width = @max(8.0, @as(f32, @floatFromInt(ex.w)) * self.map_zoom),
                    .height = @max(8.0, @as(f32, @floatFromInt(ex.h)) * self.map_zoom),
                };
                rl.drawRectangleRec(er, .{ .r = 40, .g = 190, .b = 230, .a = 80 });
                rl.drawRectangleLinesEx(er, 1.5, .sky_blue);
                if (rl.checkCollisionPointRec(mp, er) and rl.isMouseButtonPressed(.left)) {
                    if (pg.boot.bundle.package.roomIndex(ex.room)) |dest_idx| {
                        self.map_selected = dest_idx;
                        self.selected_npc = null;
                    }
                }
            }
        }

        // NPCs
        if (self.show_npcs) {
            for (room.npcs, 0..) |npc, ni| {
                if (atlas_tex) |tex| {
                    if (npc.sprite) |f| {
                        rl.drawTexturePro(
                            tex,
                            .{ .x = @floatFromInt(f.rect.x), .y = @floatFromInt(f.rect.y), .width = @floatFromInt(f.rect.w), .height = @floatFromInt(f.rect.h) },
                            .{ .x = ox + @as(f32, @floatFromInt(npc.x - f.anchor_x)) * self.map_zoom, .y = oy + @as(f32, @floatFromInt(npc.y - f.anchor_y)) * self.map_zoom, .width = @as(f32, @floatFromInt(f.rect.w)) * self.map_zoom, .height = @as(f32, @floatFromInt(f.rect.h)) * self.map_zoom },
                            .{ .x = 0, .y = 0 },
                            0,
                            .white,
                        );
                    }
                }
                const nr = rl.Rectangle{
                    .x = ox + @as(f32, @floatFromInt(npc.x)) * self.map_zoom - 6,
                    .y = oy + @as(f32, @floatFromInt(npc.y)) * self.map_zoom - 6,
                    .width = 12,
                    .height = 12,
                };
                const is_sel = if (self.selected_npc) |sn| sn == ni else false;
                rl.drawRectangleLinesEx(nr, if (is_sel) 2.5 else 1.5, if (is_sel) gui.accent_col else .gold);
                if (rl.checkCollisionPointRec(mp, nr) and rl.isMouseButtonPressed(.left)) {
                    self.selected_npc = ni;
                }
            }
        }
        rl.endScissorMode();

        // Right Inspector
        gui.panel(right, gui.panel_bg);
        gui.drawTextSlice(room.id, right.x + 12, right.y + 10, 16, gui.accent_col);
        gui.drawTextSlice(room.title, right.x + 12, right.y + 30, 13, .ray_white);
        gui.fmtDraw("Size: {d}x{d} | Draws: {d}", .{ room.width, room.height, room.draws.len }, right.x + 12, right.y + 52, 12, .light_gray);
        gui.fmtDraw("Exits: {d} | NPCs: {d}", .{ room.exits.len, room.npcs.len }, right.x + 12, right.y + 68, 12, .light_gray);

        // Zoom presets
        const zooms = [_]f32{ 0.5, 1.0, 2.0, 4.0 };
        const zlbls = [_][]const u8{ "0.5x", "1x", "2x", "4x" };
        for (zooms, zlbls, 0..) |zv, zlbl, zi| {
            if (gui.toggleButton(.{ .x = right.x + 12 + @as(i32, @intCast(zi)) * 62, .y = right.y + 94, .w = 56, .h = 24 }, zlbl, @abs(self.map_zoom - zv) < 0.05)) {
                self.map_zoom = zv;
            }
        }
        if (gui.button(.{ .x = right.x + 12, .y = right.y + 124, .w = right_w - 24, .h = 24 }, "Reset Camera", true)) {
            self.map_zoom = 1.0;
            self.map_pan_x = 16;
            self.map_pan_y = 16;
        }

        _ = gui.checkbox(right.x + 12, right.y + 162, right_w - 24, "Background Layer", &self.show_bg);
        _ = gui.checkbox(right.x + 12, right.y + 188, right_w - 24, "Foreground / Canopy", &self.show_fg);
        _ = gui.checkbox(right.x + 12, right.y + 214, right_w - 24, "Collision Grid (Blocked)", &self.show_collision);
        _ = gui.checkbox(right.x + 12, right.y + 240, right_w - 24, "Exits (Click to Jump)", &self.show_exits);
        _ = gui.checkbox(right.x + 12, right.y + 266, right_w - 24, "NPCs & Props", &self.show_npcs);

        if (self.selected_npc) |ni| if (ni < room.npcs.len) {
            const npc = room.npcs[ni];
            gui.panel(.{ .x = right.x + 10, .y = right.y + 302, .w = right_w - 20, .h = 150 }, gui.panel_alt);
            gui.drawTextSlice("Selected NPC", right.x + 18, right.y + 310, 14, gui.accent_col);
            gui.drawTextSlice(npc.id, right.x + 18, right.y + 332, 13, .ray_white);
            gui.drawTextSlice(npc.name, right.x + 18, right.y + 350, 12, .light_gray);
            gui.fmtDraw("Pos: ({d}, {d}) | Pages: {d}", .{ npc.x, npc.y, npc.pages.len }, right.x + 18, right.y + 370, 12, .light_gray);
            if (npc.pages.len > 0) gui.drawTextSlice(npc.pages[0], right.x + 18, right.y + 392, 11, .ray_white);
        };
    }
}

pub fn drawSpritesTab(self: anytype, area: gui.Rect) void {
    const left_w: i32 = 290;
    const right_w: i32 = 290;
    const left = gui.Rect{ .x = area.x, .y = area.y, .w = left_w, .h = area.h };
    const center = gui.Rect{ .x = area.x + left_w + 8, .y = area.y, .w = @max(200, area.w - left_w - right_w - 16), .h = area.h };
    const right = gui.Rect{ .x = center.x + center.w + 8, .y = area.y, .w = right_w, .h = area.h };

    gui.panel(left, gui.panel_bg);
    const cats = [_]AssetCategory{ .sheets, .raw_bgr555, .field_clips, .battle_clips, .portraits };
    for (cats, 0..) |c, ci| {
        const col = @mod(ci, 2);
        const row = ci / 2;
        const br = gui.Rect{ .x = left.x + 8 + @as(i32, @intCast(col)) * 138, .y = left.y + 8 + @as(i32, @intCast(row)) * 28, .w = 132, .h = 24 };
        if (gui.toggleButton(br, c.label(), self.sprite_cat == c)) {
            self.sprite_cat = c;
            self.sprite_list_selected = 0;
            self.sprite_scroll = 0;
            self.clip_sub_idx = 0;
            self.anim_manual_frame = null;
        }
    }
    if (gui.textBox(.{ .x = left.x + 8, .y = left.y + 114, .w = left_w - 16, .h = 26 }, "Filter Assets", &self.sprite_search, self.focused_input == .sprite_search)) {
        self.focused_input = .sprite_search;
    }

    const idx = self.asset_index orelse {
        gui.panel(center, gui.panel_bg);
        gui.drawTextSlice("Open any package in Rip & Manage first.", center.x + 20, center.y + 24, 15, .light_gray);
        gui.panel(right, gui.panel_bg);
        return;
    };

    const frame_alloc = self.frame_arena.allocator();
    var match_idx: std.ArrayList(usize) = .empty;
    const needle = self.sprite_search.slice();

    const total_in_cat: usize = switch (self.sprite_cat) {
        .sheets => idx.sheets.len,
        .raw_bgr555 => idx.raw_textures.len,
        .field_clips => idx.field_groups.len,
        .battle_clips => idx.battle_groups.len,
        .portraits => idx.portraits.len,
    };
    for (0..total_in_cat) |i| {
        const lbl: []const u8 = switch (self.sprite_cat) {
            .sheets => idx.sheets[i].label,
            .raw_bgr555 => idx.raw_textures[i].label,
            .field_clips => idx.field_groups[i].label,
            .battle_clips => idx.battle_groups[i].label,
            .portraits => idx.portraits[i].label,
        };
        if (manager_state.matchesFilter(lbl, needle)) match_idx.append(frame_alloc, i) catch break;
    }

    const row_h: i32 = 24;
    const list_top = left.y + 148;
    const vis_rows: usize = @intCast(@max(@as(i32, 1), @divTrunc(left.h - 156, row_h)));
    const mp = rl.getMousePosition();
    if (left.contains(mp.x, mp.y)) {
        const wv = rl.getMouseWheelMove();
        if (wv != 0) self.sprite_scroll -= @intFromFloat(wv * 3.0);
    }
    gui.clampScroll(&self.sprite_scroll, vis_rows, match_idx.items.len);
    const start: usize = @intCast(self.sprite_scroll);
    const end = @min(match_idx.items.len, start + vis_rows);
    for (match_idx.items[start..end], start..) |raw_i, mi| {
        const lbl: []const u8 = switch (self.sprite_cat) {
            .sheets => idx.sheets[raw_i].label,
            .raw_bgr555 => idx.raw_textures[raw_i].label,
            .field_clips => idx.field_groups[raw_i].label,
            .battle_clips => idx.battle_groups[raw_i].label,
            .portraits => idx.portraits[raw_i].label,
        };
        const ry = list_top + @as(i32, @intCast(mi - start)) * row_h;
        if (gui.toggleButton(.{ .x = left.x + 6, .y = ry, .w = left_w - 12, .h = row_h - 2 }, lbl, self.sprite_list_selected == raw_i)) {
            self.sprite_list_selected = raw_i;
            self.clip_sub_idx = 0;
            self.anim_manual_frame = null;
        }
    }

    // Center viewport
    gui.panel(center, .{ .r = 14, .g = 16, .b = 22, .a = 255 });
    if (self.show_checker) gui.drawCheckerboard(.{ .x = center.x + 2, .y = center.y + 2, .w = center.w - 4, .h = center.h - 4 });

    if (center.contains(mp.x, mp.y)) {
        const wheel = rl.getMouseWheelMove();
        if (wheel != 0) self.sprite_zoom = std.math.clamp(self.sprite_zoom * (if (wheel > 0) @as(f32, 1.25) else @as(f32, 0.8)), 0.5, 16.0);
        if (rl.isMouseButtonDown(.left) or rl.isMouseButtonDown(.middle)) {
            const delta = rl.getMouseDelta();
            self.sprite_pan_x += delta.x;
            self.sprite_pan_y += delta.y;
        }
    }

    // Right inspector panel
    gui.panel(right, gui.panel_bg);
    gui.drawTextSlice("Inspector & Animation", right.x + 12, right.y + 10, 16, gui.accent_col);
    _ = gui.checkbox(right.x + 12, right.y + 38, 128, "Checkerboard", &self.show_checker);
    _ = gui.checkbox(right.x + 146, right.y + 38, 128, "Grid", &self.show_grid);
    _ = gui.checkbox(right.x + 12, right.y + 64, 128, "Origin/Anchor", &self.show_anchor);

    const ox: f32 = @as(f32, @floatFromInt(center.x)) + self.sprite_pan_x;
    const oy: f32 = @as(f32, @floatFromInt(center.y)) + self.sprite_pan_y;

    if (self.sprite_cat == .sheets or self.sprite_cat == .raw_bgr555) {
        const is_raw = self.sprite_cat == .raw_bgr555;
        const list = if (is_raw) idx.raw_textures else idx.sheets;
        if (list.len > 0) {
            const sel = @min(self.sprite_list_selected, list.len - 1);
            const asset = list[sel];
            if (self.ensurePreviewTexture(asset, is_raw)) |tex| {
                rl.beginScissorMode(center.x + 2, center.y + 2, @max(1, center.w - 4), @max(1, center.h - 4));
                rl.drawTextureEx(tex, .{ .x = ox, .y = oy }, 0, self.sprite_zoom, .white);
                if (self.show_grid) {
                    const step: f32 = 16.0 * self.sprite_zoom;
                    var gx: f32 = 0;
                    while (gx <= @as(f32, @floatFromInt(tex.width)) * self.sprite_zoom) : (gx += step) {
                        rl.drawLineV(.{ .x = ox + gx, .y = oy }, .{ .x = ox + gx, .y = oy + @as(f32, @floatFromInt(tex.height)) * self.sprite_zoom }, .{ .r = 255, .g = 255, .b = 255, .a = 45 });
                    }
                }
                rl.endScissorMode();
                gui.drawTextSlice(asset.rel_path, right.x + 12, right.y + 100, 12, .ray_white);
                gui.fmtDraw("Dimensions: {d} x {d} px", .{ tex.width, tex.height }, right.x + 12, right.y + 120, 13, .light_gray);
                gui.fmtDraw("Zoom: {d:.2}x", .{self.sprite_zoom}, right.x + 12, right.y + 140, 13, .light_gray);
            }
            if (is_raw) {
                gui.drawTextSlice("BGR555 Stride Width:", right.x + 12, right.y + 174, 13, gui.accent_col);
                const wlabels = [_][]const u8{ "Auto", "64", "128", "256", "320", "512" };
                for (wlabels, 0..) |wl, wi| {
                    const col = @mod(wi, 3);
                    const row = wi / 3;
                    if (gui.toggleButton(.{ .x = right.x + 12 + @as(i32, @intCast(col)) * 88, .y = right.y + 196 + @as(i32, @intCast(row)) * 28, .w = 82, .h = 24 }, wl, self.bgr_width_idx == wi)) {
                        self.bgr_width_idx = wi;
                    }
                }
                if (gui.button(.{ .x = right.x + 12, .y = right.y + 270, .w = right_w - 24, .h = 28 }, "Export PNG to scratch/", true)) {
                    exportCurrentRawPng(self, asset);
                }
            }
        }
    } else if (self.sprite_cat == .portraits) {
        if (idx.portraits.len > 0) {
            const sel = @min(self.sprite_list_selected, idx.portraits.len - 1);
            const p = idx.portraits[sel];
            if (self.ensureAtlasTex(p.atlas_rel)) |tex| {
                const dw: f32 = @as(f32, @floatFromInt(p.rect.w)) * self.sprite_zoom;
                const dh: f32 = @as(f32, @floatFromInt(p.rect.h)) * self.sprite_zoom;
                rl.beginScissorMode(center.x + 2, center.y + 2, @max(1, center.w - 4), @max(1, center.h - 4));
                rl.drawTexturePro(tex, .{ .x = @floatFromInt(p.rect.x), .y = @floatFromInt(p.rect.y), .width = @floatFromInt(p.rect.w), .height = @floatFromInt(p.rect.h) }, .{ .x = ox, .y = oy, .width = dw, .height = dh }, .{ .x = 0, .y = 0 }, 0, .white);
                rl.endScissorMode();
                gui.drawTextSlice(p.label, right.x + 12, right.y + 100, 14, gui.accent_col);
                gui.fmtDraw("Rect: ({d},{d} {d}x{d})", .{ p.rect.x, p.rect.y, p.rect.w, p.rect.h }, right.x + 12, right.y + 124, 13, .light_gray);
            }
        }
    } else {
        // Field Clips or Battle Clips animation player!
        const groups = if (self.sprite_cat == .field_clips) idx.field_groups else idx.battle_groups;
        const clips = if (self.sprite_cat == .field_clips) idx.field_clips else idx.battle_clips;
        if (groups.len > 0) {
            const gsel = @min(self.sprite_list_selected, groups.len - 1);
            const grp = groups[gsel];
            const gclips = clips[grp.clip_start .. grp.clip_start + grp.clip_count];
            if (gclips.len > 0) {
                if (self.clip_sub_idx >= gclips.len) self.clip_sub_idx = 0;
                const clip = gclips[self.clip_sub_idx];
                const fi: usize = if (self.anim_manual_frame) |mf|
                    mf % @max(@as(usize, 1), clip.frames.len)
                else
                    manager_state.resolveClipFrame(clip.frames, self.anim_ticks);
                const fr = clip.frames[fi];

                if (self.ensureAtlasTex(clip.atlas_rel)) |tex| {
                    const cx_pos: f32 = @as(f32, @floatFromInt(center.x + @divTrunc(center.w, 2)));
                    const cy_pos: f32 = @as(f32, @floatFromInt(center.y + @divTrunc(center.h, 2)));
                    const dx: f32 = cx_pos - @as(f32, @floatFromInt(fr.anchor_x)) * self.sprite_zoom;
                    const dy: f32 = cy_pos - @as(f32, @floatFromInt(fr.anchor_y)) * self.sprite_zoom;
                    const dw: f32 = @as(f32, @floatFromInt(fr.rect.w)) * self.sprite_zoom;
                    const dh: f32 = @as(f32, @floatFromInt(fr.rect.h)) * self.sprite_zoom;

                    rl.beginScissorMode(center.x + 2, center.y + 2, @max(1, center.w - 4), @max(1, center.h - 4));
                    rl.drawTexturePro(tex, .{ .x = @floatFromInt(fr.rect.x), .y = @floatFromInt(fr.rect.y), .width = @floatFromInt(fr.rect.w), .height = @floatFromInt(fr.rect.h) }, .{ .x = dx, .y = dy, .width = dw, .height = dh }, .{ .x = 0, .y = 0 }, 0, .white);
                    if (self.show_grid) rl.drawRectangleLinesEx(.{ .x = dx, .y = dy, .width = dw, .height = dh }, 1.0, .sky_blue);
                    if (self.show_anchor) {
                        rl.drawLineV(.{ .x = cx_pos - 12, .y = cy_pos }, .{ .x = cx_pos + 12, .y = cy_pos }, gui.accent_col);
                        rl.drawLineV(.{ .x = cx_pos, .y = cy_pos - 12 }, .{ .x = cx_pos, .y = cy_pos + 12 }, gui.accent_col);
                    }
                    rl.endScissorMode();
                }

                // Right clip & playback buttons
                gui.drawTextSlice(grp.label, right.x + 12, right.y + 100, 14, gui.accent_col);
                gui.drawTextSlice("Select Animation / Direction:", right.x + 12, right.y + 124, 12, .light_gray);
                for (gclips, 0..) |cl, ci| {
                    const row = ci / 2;
                    const col = @mod(ci, 2);
                    if (row >= 5) break;
                    const br = gui.Rect{ .x = right.x + 12 + @as(i32, @intCast(col)) * 134, .y = right.y + 142 + @as(i32, @intCast(row)) * 28, .w = 128, .h = 24 };
                    if (gui.toggleButton(br, cl.clip_label, self.clip_sub_idx == ci)) {
                        self.clip_sub_idx = ci;
                        self.anim_manual_frame = null;
                        self.anim_ticks = 0;
                    }
                }

                const ctrl_y = right.y + 292;
                if (gui.toggleButton(.{ .x = right.x + 12, .y = ctrl_y, .w = 90, .h = 28 }, if (self.anim_playing) "Pause" else "Play", self.anim_playing)) {
                    self.anim_playing = !self.anim_playing;
                    if (self.anim_playing) self.anim_manual_frame = null;
                }
                if (gui.button(.{ .x = right.x + 108, .y = ctrl_y, .w = 80, .h = 28 }, "< Prev", true)) {
                    self.anim_playing = false;
                    const n = clip.frames.len;
                    self.anim_manual_frame = (fi + n - 1) % n;
                }
                if (gui.button(.{ .x = right.x + 194, .y = ctrl_y, .w = 80, .h = 28 }, "Next >", true)) {
                    self.anim_playing = false;
                    self.anim_manual_frame = (fi + 1) % clip.frames.len;
                }
                for (manager_state.speed_labels, 0..) |slbl, si| {
                    if (gui.toggleButton(.{ .x = right.x + 12 + @as(i32, @intCast(si)) * 66, .y = ctrl_y + 36, .w = 60, .h = 24 }, slbl, self.anim_speed_idx == si)) {
                        self.anim_speed_idx = si;
                    }
                }
                gui.fmtDraw("Frame {d}/{d} | {d} ticks | Rect ({d},{d} {d}x{d})", .{ fi + 1, clip.frames.len, fr.ticks, fr.rect.x, fr.rect.y, fr.rect.w, fr.rect.h }, right.x + 12, ctrl_y + 74, 12, .light_gray);
                gui.fmtDraw("Anchor ({d}, {d}) | Zoom {d:.1}x", .{ fr.anchor_x, fr.anchor_y, self.sprite_zoom }, right.x + 12, ctrl_y + 94, 12, .light_gray);
            }
        }
    }
}

pub fn exportCurrentRawPng(self: anytype, asset: manager_state.FileAsset) void {
    const raw = std.Io.Dir.cwd().readFileAlloc(self.io, asset.abs_path, self.gpa, .limited(8 * 1024 * 1024)) catch {
        self.setStatus("Export failed: could not read file.");
        return;
    };
    defer self.gpa.free(raw);
    var img = bgr555.decodeRgba(self.gpa, raw, manager_state.bgrWidthValue(self.bgr_width_idx), asset.is_psx15_logo) catch {
        self.setStatus("Export failed: invalid BGR555 buffer.");
        return;
    };
    defer img.deinit(self.gpa);
    const out_path = std.fs.path.joinZ(self.gpa, &.{ self.lib_root, "manager_export.png" }) catch return;
    defer self.gpa.free(out_path);
    const ok = rl.exportImage(.{
        .data = img.pixels.ptr,
        .width = @intCast(img.width),
        .height = @intCast(img.height),
        .mipmaps = 1,
        .format = .uncompressed_r8g8b8a8,
    }, out_path);
    self.setStatus(if (ok) "Exported decoded PNG to kit/work/scratch/manager_export.png" else "Export failed.");
}

pub fn drawAudioTextTab(self: anytype, area: gui.Rect) void {
    const half_w: i32 = @divTrunc(area.w - 8, 2);
    const left = gui.Rect{ .x = area.x, .y = area.y, .w = half_w, .h = area.h };
    const right = gui.Rect{ .x = area.x + half_w + 8, .y = area.y, .w = area.w - half_w - 8, .h = area.h };

    const idx = self.asset_index orelse {
        gui.panel(area, gui.panel_bg);
        gui.drawTextSlice("Open a package first to browse BGM/SFX tracks and dialogues.", area.x + 20, area.y + 24, 15, .light_gray);
        return;
    };

    const frame_alloc = self.frame_arena.allocator();

    // Left: Audio Player
    gui.panel(left, gui.panel_bg);
    gui.drawTextSlice("Audio Tracks (.wav)", left.x + 12, left.y + 10, 16, gui.accent_col);
    if (gui.textBox(.{ .x = left.x + 12, .y = left.y + 46, .w = left.w - 24, .h = 26 }, "Filter Audio", &self.audio_search, self.focused_input == .audio_search)) {
        self.focused_input = .audio_search;
    }
    // Transport controls
    const can_play = idx.audio_tracks.len > 0;
    if (gui.button(.{ .x = left.x + 12, .y = left.y + 80, .w = 90, .h = 28 }, "Play", can_play)) {
        const sel = @min(self.audio_selected, idx.audio_tracks.len - 1);
        self.playAudioTrack(idx.audio_tracks[sel].abs_path);
    }
    if (gui.button(.{ .x = left.x + 108, .y = left.y + 80, .w = 90, .h = 28 }, "Stop", self.active_music != null)) {
        self.unloadAudio();
    }
    if (gui.button(.{ .x = left.x + 210, .y = left.y + 80, .w = 34, .h = 28 }, "-", true)) {
        self.audio_volume = @max(0.0, self.audio_volume - 0.1);
        if (self.active_music) |m| rl.setMusicVolume(m, self.audio_volume);
    }
    gui.fmtDraw("Vol {d}%", .{@as(i32, @intFromFloat(self.audio_volume * 100.0))}, left.x + 250, left.y + 87, 13, .ray_white);
    if (gui.button(.{ .x = left.x + 314, .y = left.y + 80, .w = 34, .h = 28 }, "+", true)) {
        self.audio_volume = @min(1.0, self.audio_volume + 0.1);
        if (self.active_music) |m| rl.setMusicVolume(m, self.audio_volume);
    }
    if (self.active_music) |m| {
        const len = rl.getMusicTimeLength(m);
        const played = rl.getMusicTimePlayed(m);
        gui.fmtDraw("{d:.1}s / {d:.1}s", .{ played, len }, left.x + 362, left.y + 87, 13, gui.accent_col);
    }

    var aud_matches: std.ArrayList(usize) = .empty;
    for (idx.audio_tracks, 0..) |tr, ti| {
        if (manager_state.matchesFilter(tr.rel_path, self.audio_search.slice())) aud_matches.append(frame_alloc, ti) catch break;
    }
    const a_top = left.y + 118;
    const a_row_h: i32 = 24;
    const a_vis: usize = @intCast(@max(@as(i32, 1), @divTrunc(left.h - 126, a_row_h)));
    const mp = rl.getMousePosition();
    if (left.contains(mp.x, mp.y)) {
        const wv = rl.getMouseWheelMove();
        if (wv != 0) self.audio_scroll -= @intFromFloat(wv * 3.0);
    }
    gui.clampScroll(&self.audio_scroll, a_vis, aud_matches.items.len);
    const a_start: usize = @intCast(self.audio_scroll);
    const a_end = @min(aud_matches.items.len, a_start + a_vis);
    for (aud_matches.items[a_start..a_end], a_start..) |ti, mi| {
        const ry = a_top + @as(i32, @intCast(mi - a_start)) * a_row_h;
        if (gui.toggleButton(.{ .x = left.x + 10, .y = ry, .w = left.w - 20, .h = a_row_h - 2 }, idx.audio_tracks[ti].rel_path, self.audio_selected == ti)) {
            self.audio_selected = ti;
            self.playAudioTrack(idx.audio_tracks[ti].abs_path);
        }
    }

    // Right: Dialogue & Script Search
    gui.panel(right, gui.panel_bg);
    gui.drawTextSlice("Dialogue & Event Text", right.x + 12, right.y + 10, 16, gui.accent_col);
    if (gui.textBox(.{ .x = right.x + 12, .y = right.y + 46, .w = right.w - 24, .h = 26 }, "Search Dialogue Text or Room ID", &self.dlg_search, self.focused_input == .dlg_search)) {
        self.focused_input = .dlg_search;
    }
    var dlg_matches: std.ArrayList(usize) = .empty;
    const dneedle = self.dlg_search.slice();
    for (idx.dialogues, 0..) |d, di| {
        if (manager_state.matchesFilter(d.text, dneedle) or manager_state.matchesFilter(d.room_id, dneedle)) {
            dlg_matches.append(frame_alloc, di) catch break;
        }
    }
    gui.fmtDraw("Matches: {d} / {d}", .{ dlg_matches.items.len, idx.dialogues.len }, right.x + 12, right.y + 80, 12, .light_gray);

    const d_top = right.y + 102;
    const d_row_h: i32 = 34;
    const preview_h: i32 = 110;
    const d_vis: usize = @intCast(@max(@as(i32, 1), @divTrunc(right.h - 110 - preview_h, d_row_h)));
    if (right.contains(mp.x, mp.y)) {
        const wv = rl.getMouseWheelMove();
        if (wv != 0) self.dlg_scroll -= @intFromFloat(wv * 3.0);
    }
    gui.clampScroll(&self.dlg_scroll, d_vis, dlg_matches.items.len);
    const d_start: usize = @intCast(self.dlg_scroll);
    const d_end = @min(dlg_matches.items.len, d_start + d_vis);
    for (dlg_matches.items[d_start..d_end], d_start..) |di, mi| {
        const entry = idx.dialogues[di];
        const ry = d_top + @as(i32, @intCast(mi - d_start)) * d_row_h;
        const r = gui.Rect{ .x = right.x + 10, .y = ry, .w = right.w - 20, .h = d_row_h - 3 };
        gui.panel(r, if (self.dlg_selected == di) gui.btn_active else gui.panel_alt);
        gui.fmtDraw("[{s} {s}] {s}", .{ entry.room_id, entry.source_label, entry.text }, r.x + 6, r.y + 8, 12, .ray_white);
        if (r.contains(mp.x, mp.y) and rl.isMouseButtonPressed(.left)) self.dlg_selected = di;
    }

    // Full dialogue preview at bottom right
    if (idx.dialogues.len > 0) {
        const sel = @min(self.dlg_selected, idx.dialogues.len - 1);
        const entry = idx.dialogues[sel];
        const prev_r = gui.Rect{ .x = right.x + 10, .y = right.y + right.h - preview_h + 4, .w = right.w - 20, .h = preview_h - 12 };
        gui.panel(prev_r, .{ .r = 12, .g = 15, .b = 22, .a = 255 });
        gui.fmtDraw("Room: {s} | Source: {s}", .{ entry.room_id, entry.source_label }, prev_r.x + 8, prev_r.y + 8, 12, gui.accent_col);
        gui.drawTextSlice(entry.text, prev_r.x + 8, prev_r.y + 28, 13, .ray_white);
    }
}

pub fn drawPlaygroundTab(self: anytype, area: gui.Rect) void {
    const left_w: i32 = 300;
    const right_w: i32 = 290;
    const left = gui.Rect{ .x = area.x, .y = area.y, .w = left_w, .h = area.h };
    const center = gui.Rect{ .x = area.x + left_w + 8, .y = area.y, .w = @max(320, area.w - left_w - right_w - 16), .h = area.h };
    const right = gui.Rect{ .x = center.x + center.w + 8, .y = area.y, .w = right_w, .h = area.h };

    const pg = self.pg orelse {
        gui.panel(area, gui.panel_bg);
        gui.drawTextSlice("Open a compiled Journey package first to launch Battles, Duels, or Wars.", area.x + 20, area.y + 24, 15, .light_gray);
        return;
    };

    // Left: Mode & Scenario Picker
    gui.panel(left, gui.panel_bg);
    const modes_list = [_]playground.SandboxMode{ .party_battle, .duel, .war };
    for (modes_list, 0..) |m, mi| {
        if (gui.toggleButton(.{ .x = left.x + 8 + @as(i32, @intCast(mi)) * 95, .y = left.y + 8, .w = 90, .h = 28 }, m.label(), pg.active_mode == m)) {
            pg.active_mode = m;
            pg.selected_index = 0;
            self.pg_scroll = 0;
        }
    }
    if (gui.textBox(.{ .x = left.x + 8, .y = left.y + 56, .w = left_w - 16, .h = 26 }, "Search Scenarios", &self.pg_search, self.focused_input == .battle_search)) {
        self.focused_input = .battle_search;
    }
    if (gui.button(.{ .x = left.x + 8, .y = left.y + 88, .w = left_w - 16, .h = 30 }, "Launch Selected Scenario", pg.scenarioCount(pg.active_mode) > 0)) {
        pg.launchSelected() catch |err| self.setStatus(@errorName(err));
    }

    const frame_alloc = self.frame_arena.allocator();
    var matches: std.ArrayList(usize) = .empty;
    const count = pg.scenarioCount(pg.active_mode);
    for (0..count) |si| {
        const lbl = pg.scenarioLabel(pg.active_mode, si);
        if (manager_state.matchesFilter(lbl, self.pg_search.slice())) matches.append(frame_alloc, si) catch break;
    }

    const p_top = left.y + 126;
    const p_row_h: i32 = 24;
    const p_vis: usize = @intCast(@max(@as(i32, 1), @divTrunc(left.h - 134, p_row_h)));
    const mp = rl.getMousePosition();
    if (left.contains(mp.x, mp.y)) {
        const wv = rl.getMouseWheelMove();
        if (wv != 0) self.pg_scroll -= @intFromFloat(wv * 3.0);
    }
    gui.clampScroll(&self.pg_scroll, p_vis, matches.items.len);
    const start: usize = @intCast(self.pg_scroll);
    const end = @min(matches.items.len, start + p_vis);
    for (matches.items[start..end], start..) |si, mi| {
        const ry = p_top + @as(i32, @intCast(mi - start)) * p_row_h;
        if (gui.toggleButton(.{ .x = left.x + 6, .y = ry, .w = left_w - 12, .h = p_row_h - 2 }, pg.scenarioLabel(pg.active_mode, si), pg.selected_index == si)) {
            pg.selected_index = si;
            pg.launchSelected() catch |err| self.setStatus(@errorName(err));
        }
    }

    // Center: 4:3 Live Viewport inside center rect
    gui.panel(center, .{ .r = 10, .g = 12, .b = 18, .a = 255 });
    const avail_w: f32 = @floatFromInt(@max(1, center.w - 16));
    const avail_h: f32 = @floatFromInt(@max(1, center.h - 16));
    const scale = @min(avail_w / 640.0, avail_h / 480.0);
    const dw: i32 = @intFromFloat(640.0 * scale);
    const dh: i32 = @intFromFloat(480.0 * scale);
    const dst = gui.Rect{
        .x = center.x + @divTrunc(center.w - dw, 2),
        .y = center.y + @divTrunc(center.h - dh, 2),
        .w = dw,
        .h = dh,
    };
    if (self.pg_view) |*pv| {
        pv.renderToCanvas(pg, self.utf8_font);
        pv.drawDestination(pg, dst);
    }

    // Right: Debugger & Cheats Inspector
    gui.panel(right, gui.panel_bg);
    gui.drawTextSlice("Debug Inspector", right.x + 12, right.y + 10, 16, gui.accent_col);
    if (gui.toggleButton(.{ .x = right.x + 12, .y = right.y + 36, .w = 84, .h = 26 }, if (pg.paused) "Resume" else "Pause", pg.paused)) {
        pg.paused = !pg.paused;
    }
    if (gui.button(.{ .x = right.x + 102, .y = right.y + 36, .w = 84, .h = 26 }, "Step +1", true)) {
        pg.paused = true;
        pg.tickStep(1, .{}, .{}) catch {};
    }
    if (gui.button(.{ .x = right.x + 192, .y = right.y + 36, .w = 86, .h = 26 }, "Step +10", true)) {
        pg.paused = true;
        pg.tickStep(10, .{}, .{}) catch {};
    }
    for (manager_state.speed_labels, 0..) |slbl, si| {
        if (gui.toggleButton(.{ .x = right.x + 12 + @as(i32, @intCast(si)) * 66, .y = right.y + 68, .w = 60, .h = 24 }, slbl, pg.speed_idx == si)) {
            pg.speed_idx = si;
        }
    }
    if (gui.button(.{ .x = right.x + 12, .y = right.y + 98, .w = 130, .h = 26 }, "Reset Scenario", true)) {
        pg.launchSelected() catch {};
    }
    gui.fmtDraw("Seed: {d}", .{pg.seed}, right.x + 152, right.y + 104, 13, .ray_white);
    if (gui.button(.{ .x = right.x + 12, .y = right.y + 130, .w = 64, .h = 24 }, "Seed-1", true)) {
        pg.seed -|= 1;
        pg.launchSelected() catch {};
    }
    if (gui.button(.{ .x = right.x + 82, .y = right.y + 130, .w = 64, .h = 24 }, "Seed+1", true)) {
        pg.seed +%= 1;
        pg.launchSelected() catch {};
    }
    if (gui.button(.{ .x = right.x + 152, .y = right.y + 130, .w = 126, .h = 24 }, "Seed +1000", true)) {
        pg.seed +%= 1000;
        pg.launchSelected() catch {};
    }

    // Cheats
    gui.drawTextSlice("Party / Combat Cheats:", right.x + 12, right.y + 168, 13, gui.accent_col);
    if (gui.button(.{ .x = right.x + 12, .y = right.y + 188, .w = 62, .h = 26 }, "Lv -5", true)) pg.adjustPartyLevel(-5);
    if (gui.button(.{ .x = right.x + 80, .y = right.y + 188, .w = 62, .h = 26 }, "Lv +5", true)) pg.adjustPartyLevel(5);
    if (gui.button(.{ .x = right.x + 148, .y = right.y + 188, .w = 130, .h = 26 }, "Heal + Refill MP", true)) {
        pg.healParty();
        pg.refillMp();
    }
    if (gui.button(.{ .x = right.x + 12, .y = right.y + 220, .w = 130, .h = 26 }, "1-HP Enemies", true)) {
        pg.setEnemiesOneHp();
    }

    // Mode-specific controls & telemetry
    gui.fmtDraw("Mode: {s}   Tick: {d}", .{ @tagName(pg.state.mode), pg.state.elapsed_ticks }, right.x + 12, right.y + 260, 13, .ray_white);
    var ty = right.y + 284;
    switch (pg.state.mode) {
        .battle, .defeat => {
            gui.fmtDraw("Battle Phase: {s}", .{@tagName(pg.state.combat.phase)}, right.x + 12, ty, 13, gui.accent_col);
            ty += 22;
            for (0..pg.state.combat.partyCount()) |i| {
                const m = pg.state.combat.progress.party.at(i);
                const ch = pg.state.combat.characterAt(i);
                gui.fmtDraw("{s} L{d} {d}/{d}", .{ m.name, ch.level, m.hp, m.max_hp }, right.x + 12, ty, 12, .ray_white);
                ty += 16;
            }
            ty += 6;
            for (0..pg.state.combat.enemyCount()) |ei| {
                const nm = pg.state.combat.name(pg.state.combat.partyCount() + ei);
                gui.fmtDraw("Foe {d}: {s} HP {d}", .{ ei + 1, nm, pg.state.combat.enemy_hp[ei] }, right.x + 12, ty, 12, .orange);
                ty += 16;
            }
        },
        .duel => {
            _ = gui.checkbox(right.x + 12, ty, 240, "Reveal Opponent AI Tell", &pg.reveal_duel_tell);
            ty += 28;
            if (pg.state.active_duel) |ad| {
                gui.fmtDraw("Phase: {s} | Round {d}", .{ @tagName(ad.state.phase), ad.state.round }, right.x + 12, ty, 12, .light_gray);
                ty += 20;
                if (pg.reveal_duel_tell) {
                    gui.fmtDraw("AI Choice: {s}", .{@tagName(ad.state.opponent)}, right.x + 12, ty, 13, .orange);
                    ty += 20;
                }
                if (gui.button(.{ .x = right.x + 12, .y = ty, .w = 82, .h = 26 }, "Attack", true)) pg.duelCommand(.attack) catch {};
                if (gui.button(.{ .x = right.x + 100, .y = ty, .w = 82, .h = 26 }, "Defend", true)) pg.duelCommand(.defend) catch {};
                if (gui.button(.{ .x = right.x + 188, .y = ty, .w = 90, .h = 26 }, "Desperate", true)) pg.duelCommand(.desperate_attack) catch {};
            }
        },
        .war => {
            const labels = if (pg.state.s2_active_war != null)
                [_][]const u8{ "Advance", "Hold", "Charge", "Retreat" }
            else
                [_][]const u8{ "Charge", "Bow", "Magic", "Special" };
            for (labels, 0..) |lbl, ci| {
                const col = @mod(ci, 2);
                const row = ci / 2;
                if (gui.button(.{ .x = right.x + 12 + @as(i32, @intCast(col)) * 136, .y = ty + @as(i32, @intCast(row)) * 30, .w = 130, .h = 26 }, lbl, true)) {
                    pg.warCommand(ci);
                }
            }
        },
        else => {},
    }
}
