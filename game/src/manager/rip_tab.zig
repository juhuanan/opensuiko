//! Rip & Manage tab UI renderer for `suikoden-manager`.
const std = @import("std");
const rl = @import("raylib");
const gui = @import("gui.zig");

pub fn draw(app: anytype, area: gui.Rect) void {
    const left_w: i32 = 340;
    const left = gui.Rect{ .x = area.x, .y = area.y, .w = left_w, .h = area.h };
    const right = gui.Rect{ .x = area.x + left_w + 8, .y = area.y, .w = area.w - left_w - 8, .h = area.h };

    // Left: Package Library
    gui.panel(left, gui.panel_bg);
    gui.drawTextSlice("Installed Library", left.x + 10, left.y + 10, 16, gui.accent_col);
    if (gui.button(.{ .x = left.x + left_w - 178, .y = left.y + 6, .w = 78, .h = 26 }, "Folder...", true)) {
        app.chooseLibraryFolder();
    }
    if (gui.button(.{ .x = left.x + left_w - 94, .y = left.y + 6, .w = 84, .h = 26 }, "Refresh", true)) {
        app.rescanLibrary() catch {};
    }
    gui.drawTextSlice(app.lib_root, left.x + 10, left.y + 34, 12, .light_gray);

    const row_h: i32 = 44;
    const list_top = left.y + 54;
    const vis_rows: usize = @intCast(@max(@as(i32, 1), @divTrunc(left.h - 64, row_h)));
    if (app.lib) |lib| {
        const mp = rl.getMousePosition();
        if (left.contains(mp.x, mp.y)) {
            const wheel = rl.getMouseWheelMove();
            if (wheel != 0) app.lib_scroll -= @intFromFloat(wheel * 2.0);
        }
        gui.clampScroll(&app.lib_scroll, vis_rows, lib.entries.len);
        const start: usize = @intCast(app.lib_scroll);
        const end = @min(lib.entries.len, start + vis_rows);
        for (lib.entries[start..end], start..) |entry, idx| {
            const ry = list_top + @as(i32, @intCast(idx - start)) * row_h;
            const r = gui.Rect{ .x = left.x + 8, .y = ry, .w = left_w - 16, .h = row_h - 4 };
            const active = app.lib_selected == idx;
            gui.panel(r, if (active) gui.btn_active else gui.panel_alt);
            gui.drawTextSlice(entry.name, r.x + 8, r.y + 5, 14, if (active) gui.accent_col else .ray_white);
            gui.fmtDraw("{s} | {s} | {s}", .{ entry.kind.label(), entry.release, entry.disc_id }, r.x + 8, r.y + 23, 11, .light_gray);
            if (gui.button(.{ .x = r.x + r.w - 60, .y = r.y + 8, .w = 52, .h = 24 }, "Open", true)) {
                app.lib_selected = idx;
                app.openPackage(entry.path, entry.name) catch app.setStatus("Failed to open package.");
            } else if (r.contains(mp.x, mp.y) and rl.isMouseButtonPressed(.left)) {
                app.lib_selected = idx;
            }
        }
        if (lib.entries.len == 0) {
            gui.drawTextSlice("No packages found in scratch root.", left.x + 12, list_top + 12, 13, .gray);
        }
    }

    // Right top: Source Ripper & Compiler
    const top_h: i32 = 270;
    const form = gui.Rect{ .x = right.x, .y = right.y, .w = right.w, .h = top_h };
    gui.panel(form, gui.panel_bg);
    gui.drawTextSlice("Disc / Folder Auto-Detector & Asset Ripper (Drag & Drop supported)", form.x + 12, form.y + 10, 16, gui.accent_col);

    if (gui.textBox(.{ .x = form.x + 12, .y = form.y + 52, .w = form.w - 322, .h = 28 }, "Source Disc Image (.bin / .iso) or PC Directory", &app.src_field, app.focused_input == .src)) {
        app.focused_input = .src;
    }
    if (gui.button(.{ .x = form.x + form.w - 302, .y = form.y + 52, .w = 96, .h = 28 }, "Scan Drives", app.last_job_status != .running)) {
        app.scanDrives();
    }
    if (gui.button(.{ .x = form.x + form.w - 200, .y = form.y + 52, .w = 84, .h = 28 }, "Browse...", app.last_job_status != .running)) {
        app.browseSource();
    }
    if (gui.button(.{ .x = form.x + form.w - 110, .y = form.y + 52, .w = 98, .h = 28 }, "Detect", app.last_job_status != .running)) {
        app.startDetect();
    }

    // Detection pill
    if (app.detected) |d| {
        gui.panel(.{ .x = form.x + 12, .y = form.y + 88, .w = form.w - 24, .h = 30 }, gui.panel_alt);
        gui.fmtDraw("Detected: {s} | Platform: {s} | Release: {s} | Disc: {s}", .{ d.kind, d.platform, d.release, d.disc_id }, form.x + 20, form.y + 96, 13, gui.green_badge);
    } else {
        gui.panel(.{ .x = form.x + 12, .y = form.y + 88, .w = form.w - 24, .h = 30 }, gui.panel_alt);
        gui.drawTextSlice("No source detected yet. Drop a file/folder anywhere on this window.", form.x + 20, form.y + 96, 13, .light_gray);
    }

    if (gui.textBox(.{ .x = form.x + 12, .y = form.y + 144, .w = 280, .h = 28 }, "Output Folder Name (under library root)", &app.out_field, app.focused_input == .out)) {
        app.focused_input = .out;
    }

    // Scope buttons
    gui.drawTextSlice("Export Scope:", form.x + 312, form.y + 126, 13, .light_gray);
    const scopes = [_][]const u8{ "Opening", "Chapter 1", "Full Game", "Custom" };
    for (scopes, 0..) |slbl, si| {
        const bx = form.x + 312 + @as(i32, @intCast(si)) * 96;
        if (gui.toggleButton(.{ .x = bx, .y = form.y + 144, .w = 90, .h = 28 }, slbl, app.scope_idx == si)) {
            app.scope_idx = si;
        }
    }
    if (app.scope_idx == 3) {
        if (gui.textBox(.{ .x = form.x + 704, .y = form.y + 144, .w = @max(120, form.w - 716), .h = 28 }, "Custom Area IDs", &app.scope_custom_field, app.focused_input == .custom_scope)) {
            app.focused_input = .custom_scope;
        }
    }

    // Options & Rip trigger
    _ = gui.checkbox(form.x + 12, form.y + 188, 250, "Include Opening & Cutscene Movies", &app.opening_movie);
    if (gui.toggleButton(.{ .x = form.x + 200, .y = form.y + 186, .w = 180, .h = 26 }, if (app.psp_game_s1) "PSP Game: Suikoden I" else "PSP Game: Suikoden II", app.psp_game_s1)) {
        app.psp_game_s1 = !app.psp_game_s1;
    }
    const can_rip = app.last_job_status != .running;
    if (gui.button(.{ .x = form.x + 12, .y = form.y + 224, .w = 220, .h = 34 }, if (can_rip) "Rip & Compile Package" else "Running Job...", can_rip)) {
        app.startInstall();
    }
    gui.fmtDraw("Status: {s}", .{@tagName(app.last_job_status)}, form.x + 250, form.y + 234, 14, switch (app.last_job_status) {
        .idle => .light_gray,
        .running => gui.accent_col,
        .succeeded => gui.green_badge,
        .failed => gui.red_badge,
    });

    // Right bottom: Live job log
    const log_r = gui.Rect{ .x = right.x, .y = right.y + top_h + 8, .w = right.w, .h = right.h - top_h - 8 };
    gui.panel(log_r, .{ .r = 12, .g = 15, .b = 22, .a = 255 });
    gui.drawTextSlice("Compiler / Validation Output Log", log_r.x + 10, log_r.y + 8, 14, gui.accent_col);
    if (app.cached_job_snap) |snap| {
        var line_y = log_r.y + 32;
        var it = std.mem.splitScalar(u8, snap.output, '\n');
        while (it.next()) |line| {
            if (line_y + 16 >= log_r.y + log_r.h) break;
            if (line.len > 0) gui.drawTextSlice(line, log_r.x + 12, line_y, 12, .ray_white);
            line_y += 15;
        }
    }
}
