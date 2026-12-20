const std = @import("std");
const rl = @import("raylib");
const field = @import("field");
const pause = @import("pause_menu");
const ui = @import("ui");
const layout = @import("menu_layout");
fn menuText(context: *const ui.Context, caption: []const u8, x: i32, y: i32, size: i32, color: rl.Color) void {
    context.text(context.label(.menu, caption, caption), x, y, size, color);
}

fn drawYesNo(context: *const ui.Context, yes: bool, x: i32, y: i32, size: i32, color: rl.Color) void {
    const yes_text = context.label(.menu, "Yes", "Yes");
    const no_text = context.label(.menu, "No", "No");
    context.numberText("{s}{s}    {s}{s}", .{ if (yes) "> " else "  ", yes_text, if (!yes) "> " else "  ", no_text }, x, y, size, color);
}

fn frame(context: *const ui.Context, rect: layout.Rect) void {
    context.window(rect.x, rect.y, rect.w, rect.h);
}

const library_pages = [_]struct { title: []const u8, lines: [3][]const u8 }{
    .{ .title = "Travel", .lines = .{ "An inn restores health and rune charges.", "Rest before leaving a town for a long trip.", "Use a floating orb to record your progress." } },
    .{ .title = "Formation", .lines = .{ "Short weapons need a place in the front row.", "Long weapons can attack from the back row.", "Check each weapon's range before moving a fighter." } },
    .{ .title = "Runes", .lines = .{ "A Rune Master can attach or remove many runes.", "Spell charges belong to individual spell levels.", "Check which charges remain before a long fight." } },
    .{ .title = "Equipment", .lines = .{ "A blacksmith can sharpen the weapon you carry.", "Each shop has a limit on how far it can sharpen.", "Use the equipment menu to wear purchased gear." } },
    .{ .title = "Supplies", .lines = .{ "Deposit spare supplies in the castle's storage.", "Withdraw them before setting out again.", "An appraiser can identify an unfamiliar urn." } },
    .{ .title = "Dueling", .lines = .{ "Attack beats Defend.", "Defend counters a Wild Attack.", "Wild Attack beats Attack." } },
    .{ .title = "Headquarters", .lines = .{ "The castle tablet records the people you recruit.", "Open a listed entry to inspect it.", "Visit again after finding new allies." } },
    .{ .title = "Returning", .lines = .{ "Use the Blinking Mirror outdoors on the world map.", "It brings the party back to headquarters.", "Talk to Viki to set out for another destination." } },
};

fn drawJukebox(menu: *const pause.State, context: *const ui.Context) void {
    const catalogue = menu.region_bgm.?;
    context.window(24, 26, 464, 370);
    menuText(context, "Kasios's music player", 48, 48, 22, .gold);
    for (catalogue.jukebox, 0..) |id, index| {
        const x: i32 = 48 + 220 * @as(i32, @intCast(index / 8));
        const y: i32 = 99 + 25 * @as(i32, @intCast(index % 8));
        const color: rl.Color = if (menu.jukebox_playing == index) .gold else .ray_white;
        if (menu.slot == index) context.selection(x - 4, y - 3, 206, 24);
        if (catalogue.trackById(id).?.title) |title| context.text(title, x, y, 15, color) else context.numberText("Track {d}", .{index + 1}, x, y, 15, color);
    }
    if (menu.jukebox_failed) menuText(context, "This track could not be played.", 48, 310, 15, .gold);
    menuText(context, "Arrows: browse   Confirm: play or stop   Cancel: return", 48, 350, 14, .light_gray);
}

fn drawSoundTheme(menu: *const pause.State, game: *const field.State, context: *const ui.Context) void {
    const Theme = field.game_state.event_runtime.SoundTheme;
    const story = game.progress.story.scenario orelse return;
    const names = [_][]const u8{ "Standard", "Chime", "Reed", "Pulse", "Pluck" };
    context.window(40, 32, 432, 352);
    menuText(context, "Sound themes", 66, 58, 22, .gold);
    var y: i32 = 112;
    for (names, 0..) |name, index| {
        const theme: Theme = @fromBackingInt(@intCast(index));
        if (!story.hasSoundTheme(theme)) continue;
        if (menu.sound_theme_cursor == theme) context.selection(62, y - 3, 386, 28);
        context.text(name, 76, y, 17, .ray_white);
        if (story.sound_theme == theme) menuText(context, "Selected", 330, y, 16, .gold);
        y += 34;
    }
    if (y == 146) menuText(context, "Bring a Sound Set to unlock another theme.", 66, 182, 14, .light_gray);
    menuText(context, "Arrows: browse   Confirm: apply and hear", 66, 306, 14, .light_gray);
    menuText(context, "Cancel: return", 66, 334, 14, .light_gray);
}

fn drawWindowAppearance(menu: *const pause.State, context: *const ui.Context) void {
    const names = [_][]const u8{ "Classic", "Rounded", "Double", "Corners", "Inset" };
    const colors = [_][]const u8{ "Blue", "Slate", "Forest", "Teal", "Plum", "Burgundy", "Bronze", "Graphite" };
    const appearance = context.appearance;
    context.window(24, 24, 464, 376);
    menuText(context, "Window appearance", 48, 48, 22, .gold);
    context.window(70, 114, 372, 142);
    context.numberText("Style    {s}", .{names[@backingInt(appearance.style)]}, 94, 150, 17, if (menu.phase == .window_style) .gold else .ray_white);
    context.numberText("Color    {s}", .{colors[@backingInt(appearance.color)]}, 94, 196, 17, if (menu.phase == .window_color) .gold else .ray_white);
    menuText(context, if (menu.phase == .window_style) "Arrows: change style   Confirm: choose color" else "Arrows: change color   Confirm: finish", 48, 323, 14, .light_gray);
    menuText(context, "Cancel: return", 48, 351, 14, .light_gray);
}

fn drawLibrary(menu: *const pause.State, game: *const field.State, context: *const ui.Context) void {
    context.window(24, 22, 464, 378);
    if (menu.phase == .library_reading) {
        const page = library_pages[menu.slot];
        context.numberText("Old Book Vol. {d}  /  {s}", .{ menu.slot + 1, page.title }, 48, 50, 22, .gold);
        for (page.lines, 0..) |line, index| context.text(line, 48, 134 + 38 * @as(i32, @intCast(index)), 16, .ray_white);
        menuText(context, "Confirm or Cancel to close the book", 48, 351, 14, .light_gray);
        return;
    }
    menuText(context, "Library", 48, 50, 22, .gold);
    const books = if (game.progress.story.scenario) |story| story.library_books else 0;
    if (books == 0) {
        menuText(context, "There are no books on the shelf yet.", 48, 124, 16, .ray_white);
        menuText(context, "Cancel to return", 48, 351, 14, .light_gray);
        return;
    }
    for (0..library_pages.len) |index| {
        if (books & (@as(u8, 1) << @as(u3, @intCast(index))) == 0) continue;
        const y = 100 + 27 * @as(i32, @intCast(index));
        if (menu.slot == index) context.selection(44, y - 2, 414, 23);
        context.numberText("Old Book Vol. {d}  /  {s}", .{ index + 1, library_pages[index].title }, 48, y, 16, .ray_white);
    }
    menuText(context, "Up/Down: choose   Confirm: read   Cancel: return", 48, 351, 14, .light_gray);
}

fn drawTablet(view: *const pause.tablet.View, game: *const field.State, context: *const ui.Context) void {
    const page = pause.tablet.source.page(view.cursor).?;
    const hero_name = for (game.progress.party.items()) |member| {
        if (std.mem.eql(u8, member.id, "hero")) break member.name;
    } else "Hero";
    context.window(12, 12, 488, 408);
    menuText(context, "Stars of Destiny", 28, 28, 22, .gold);
    context.numberText("{d} listed   Page {d}/{d}", .{ view.listedCount(), page.index + 1, pause.tablet.data.page_count }, 28, 57, 15, .ray_white);
    for (page.start..page.end + 1) |i| {
        const entry: u8 = @intCast(i);
        const x: i32 = 28 + 232 * @as(i32, entry % 2);
        const y: i32 = 94 + 26 * @as(i32, (entry - page.start) / 2);
        const listed = view.listed(entry);
        const record = pause.tablet.source.entry(entry).?;
        const name = if (!listed) "-" else if (pause.tablet.source.nameKind(record) == .player_named) hero_name else record.name;
        if (view.cursor == entry) context.selection(x - 4, y - 3, 222, 23);
        context.text(name, x, y, 16, if (listed) .ray_white else .gray);
    }
    if (view.lastReveal()) |reveal| {
        const record = pause.tablet.source.entry(reveal.entry).?;
        context.text(if (pause.tablet.source.nameKind(record) == .player_named) hero_name else reveal.name, 28, 330, 18, .gold);
    }
    menuText(context, "Arrows: browse   Confirm: reveal   Cancel: return", 28, 381, 14, .light_gray);
}

fn stackName(context: *const ui.Context, item: field.items.Stack) []const u8 {
    const fallback = item.name();
    return context.label(.item, if (item.identified) @tagName(item.id) else fallback, fallback);
}

fn drawPauseBackdrop(menu: *const pause.State, game: *const field.State, room: field.Room, context: *const ui.Context) void {
    frame(context, layout.top);
    menuText(context, "Suikoden", 22, 17, 18, .ray_white);
    context.numberText("{d} bits", .{game.progress.money}, 366, 18, 16, .ray_white);
    frame(context, layout.commands);
    var visible_row: i32 = 0;
    for (pause.labels, 0..) |label, index| {
        const command: pause.Command = @fromBackingInt(@as(u4, @intCast(index)));
        if (menu.travel_context and !menu.isEnabled(command)) continue;
        if (menu.opening_context and (command == .storage or command == .appraisal)) continue;
        const y: i32 = 60 + visible_row * 26;
        visible_row += 1;
        if (command == menu.selected) context.selection(14, y - 2, 130, 22);
        if (command == menu.selected) context.selectedText(">", 18, y, 17, .ray_white);
        const translated = context.label(.menu, @tagName(command), label);
        if (command == menu.selected) context.selectedText(translated, 38, y, 17, .ray_white) else context.text(translated, 38, y, 17, if (menu.isEnabled(command)) .ray_white else .{ .r = 110, .g = 125, .b = 160, .a = 255 });
    }
    for (0..6) |index| {
        const x: i32 = 158 + @as(i32, @intCast(index % 2)) * 174;
        const y: i32 = 48 + @as(i32, @intCast(index / 2)) * 104;
        frame(context, layout.party(index));
        if (index >= game.progress.party.len) continue;
        const member = game.progress.party.at(index).*;
        rl.beginScissorMode(x + 4, y + 4, 162, 90);
        context.text(context.memberName(member), x + 10, y + 11, 17, .ray_white);
        context.numberText("{s} {d}/{d}", .{ context.label(.menu, "HP", "HP"), member.hp, member.max_hp }, x + 10, y + 37, 15, .ray_white);
        rl.drawRectangle(x + 10, y + 61, 148, 5, .{ .r = 4, .g = 8, .b = 34, .a = 255 });
        rl.drawRectangle(x + 10, y + 61, @intCast(@as(u32, member.hp) * 148 / member.max_hp), 5, .green);
        if (member.balloons > 0) context.numberText("{s} B{d}", .{ @tagName(member.status), member.balloons }, x + 10, y + 75, 12, .gold) else context.text(@tagName(member.status), x + 10, y + 75, 12, if (member.status == .healthy) .light_gray else .gold);
        rl.endScissorMode();
    }
    frame(context, layout.room);
    context.text(room.title, 170, 366, 14, .ray_white);
    menuText(context, "Up/Down: choose    Z/Enter: select    X/Esc: back", 16, 407, 12, .light_gray);
}

fn drawBathhouse(menu: *const pause.State, context: *const ui.Context) void {
    frame(context, layout.detail);
    menuText(context, "Bathhouse", 174, 65, 22, .gold);
    if (menu.phase == .bathhouse) {
        menuText(context, "Take a bath?", 174, 135, 19, .ray_white);
        drawYesNo(context, menu.yes, 174, 185, 19, .gold);
    } else {
        menuText(context, "Steam rises from the warm water.", 174, 135, 17, .ray_white);
        menuText(context, "Confirm to leave", 174, 185, 16, .gold);
    }
}

fn drawAppraisal(menu: *const pause.State, game: *const field.State, context: *const ui.Context) void {
    frame(context, layout.detail);
    menuText(context, "Appraisal", 174, 65, 22, .gold);
    if (menu.is_s2) {
        menuText(context, "Party Bag", 174, 100, 18, .sky_blue);
        const bag = menu.s2BagItems();
        const start = menu.slot -| 7;
        const rows = context.menuList(168, 142, 23, 15);
        if (bag.len == 0) menuText(context, "No items.", 174, 142, 18, .light_gray);
        for (start..@min(bag.len, start + 9)) |i| {
            const offer = bag[i];
            rows.row(i - start, i == menu.slot, offer.name, if (offer.category == 4) .ray_white else .gray);
        }
        if (menu.phase == .confirm_appraisal and menu.slot < bag.len) {
            frame(context, layout.dialog);
            context.numberText("Appraise {s} for 100 potch?", .{bag[menu.slot].name}, 80, 174, 18, .ray_white);
            drawYesNo(context, menu.yes, 100, 230, 20, .gold);
        } else if (menu.phase == .appraisal_notice) {
            frame(context, layout.notice);
            context.text(menu.message, 48, 191, 17, .gold);
        }
        return;
    }
    const inventory = game.progress.party.at(menu.member).inventory;
    context.numberText("< {s} >", .{context.memberName(game.progress.party.at(menu.member))}, 174, 100, 18, .sky_blue);
    const rows = context.menuList(168, 142, 23, 15);
    for (inventory.slots, 0..) |slot, i| if (slot) |item| {
        rows.row(i, i == menu.slot, stackName(context, item), if (item.identified) .gray else .ray_white);
    };
    if (menu.phase == .confirm_appraisal) {
        const item = inventory.slots[menu.slot].?;
        var fee: u32 = 0;
        for (game.item_rules.?.appraisals) |record| if (record.id == item.id) {
            fee = record.fee;
        };
        frame(context, layout.dialog);
        context.numberText("Appraise this urn for {d} bits?", .{fee}, 80, 174, 18, .ray_white);
        drawYesNo(context, menu.yes, 100, 230, 20, .gold);
    } else if (menu.phase == .appraisal_notice) {
        frame(context, layout.notice);
        context.text(menu.message, 48, 191, 17, .gold);
    }
}

fn drawStorage(menu: *const pause.State, context: *const ui.Context) void {
    frame(context, layout.detail);
    menuText(context, "Storage", 174, 65, 22, .gold);
    const rows = context.menuList(174, 130, 48, 20);
    for ([_][]const u8{ "Deposit", "Withdraw", "End" }, 0..) |label, i| {
        rows.row(i, menu.service_action == i, context.label(.menu, label, label), .ray_white);
    }
    menuText(context, "254 bundles per item type.", 174, 304, 15, .sky_blue);
    menuText(context, "Supplies withdraw at full uses.", 174, 330, 15, .light_gray);
}

fn drawStorageItems(menu: *const pause.State, game: *const field.State, context: *const ui.Context) void {
    frame(context, layout.detail);
    menuText(context, if (menu.storage_withdraw) "Withdraw" else "Deposit", 174, 65, 22, .gold);
    const rows = context.menuList(168, 142, 23, 14);
    if (menu.is_s2) {
        menuText(context, if (menu.storage_withdraw) "Warehouse" else "Party Bag", 174, 103, 18, .sky_blue);
        const items = if (menu.storage_withdraw) menu.s2StorageItems() else menu.s2BagItems();
        const start = menu.slot -| 7;
        if (items.len == 0) menuText(context, "No items.", 174, 153, 18, .light_gray);
        for (start..@min(items.len, start + 9)) |i| {
            const offer = items[i];
            rows.rowFmt(i - start, i == menu.slot, "{s}  {d}p", .{ offer.name, offer.price }, .ray_white);
        }
        if (menu.phase == .confirm_storage and menu.slot < items.len) {
            frame(context, layout.dialog);
            context.numberText("{s} {s}?", .{ if (menu.storage_withdraw) "Withdraw" else "Deposit", items[menu.slot].name }, 80, 172, 17, .ray_white);
            drawYesNo(context, menu.yes, 100, 230, 20, .gold);
        } else if (menu.phase == .storage_notice) {
            context.window(24, 166, 464, 116);
            context.text(menu.message, 38, 191, 16, .gold);
        }
        return;
    }
    context.numberText("< {s} >", .{context.memberName(game.progress.party.at(menu.member))}, 174, 103, 18, .sky_blue);
    const count = if (menu.storage_withdraw) game.progress.storage.count() else game.progress.party.at(menu.member).inventory.count();
    const start = menu.slot -| 7;
    if (count == 0) menuText(context, "No items.", 174, 153, 18, .light_gray);
    for (start..@min(count, start + 9)) |i| {
        const item = if (menu.storage_withdraw) game.progress.storage.itemAt(i).? else game.progress.party.at(menu.member).inventory.slots[i].?.id;
        const label = if (menu.storage_withdraw)
            context.label(.item, @tagName(item), item.name())
        else
            stackName(context, game.progress.party.at(menu.member).inventory.slots[i].?);
        rows.rowFmt(i - start, i == menu.slot, "{s}  x{d}", .{ label, game.progress.storage.quantity(item) }, .ray_white);
    }
    if (menu.phase == .confirm_storage) {
        frame(context, layout.dialog);
        context.numberText("{s} {s}?", .{ context.label(.menu, if (menu.storage_withdraw) "Withdraw" else "Deposit", if (menu.storage_withdraw) "Withdraw" else "Deposit"), context.label(.item, @tagName(menu.storage_id.?), menu.storage_id.?.name()) }, 80, 172, 17, .ray_white);
        drawYesNo(context, menu.yes, 100, 230, 20, .gold);
    } else if (menu.phase == .storage_notice) {
        context.window(24, 166, 464, 116);
        context.text(menu.message, 38, 191, 16, .gold);
    }
}

fn drawSaveSlots(menu: *const pause.State, context: *const ui.Context) void {
    frame(context, layout.detail);
    menuText(context, if (menu.phase == .save_slots) "Save slot" else "Load slot", 174, 64, 21, .gold);
    for (menu.summaries, 0..) |entry, i| {
        const y: i32 = 102 + @as(i32, @intCast(i)) * 82;
        context.numberText("{s}{d}: {s}", .{ if (menu.save_slot == i) "> " else "  ", i + 1, entry.name.text() }, 170, y, 15, if (entry.status == .future) .gray else .ray_white);
        if (entry.status == .ready or entry.status == .backup) {
            context.text(entry.scene, 190, y + 21, 13, .sky_blue);
            context.numberText("{s} Lv{d}  {d}:{d:0>2}", .{ entry.leaderName(), entry.level, @min(9999, entry.seconds / 3600), entry.seconds / 60 % 60 }, 190, y + 39, 12, .ray_white);
            if (entry.status == .backup) menuText(context, "Recovery copy", 190, y + 55, 11, .gold);
        } else context.text(switch (entry.status) {
            .empty => "Empty",
            .damaged => "Damaged",
            .future => "Newer save format",
            else => unreachable,
        }, 190, y + 25, 13, .light_gray);
    }
    menuText(context, "Choose a slot. X/Esc: return", 174, 361, 14, .light_gray);
}

fn drawNameSave(menu: *const pause.State, context: *const ui.Context) void {
    context.window(64, 112, 384, 190);
    menuText(context, "Name this save", 82, 130, 22, .gold);
    context.text(menu.save_label.text(), 82, 174, 17, .ray_white);
    menuText(context, "Type / Backspace, or keep the name.", 82, 215, 14, .sky_blue);
    menuText(context, "Enter/Confirm: continue   Esc/Cancel: return", 82, 258, 14, .light_gray);
}

fn drawSetup(menu: *const pause.State, context: *const ui.Context) void {
    frame(context, layout.detail);
    menuText(context, "Setup", 174, 56, 19, .gold);
    const base_names = [_][]const u8{ "Music", "Sound effects", "Display", "VSync", "Aspect", "Scaling", "Refresh", "Shader", "Controls" };
    const start_y: i32 = if (menu.is_s2) 82 else 88;
    const step_y: i32 = if (menu.is_s2) 20 else 26;
    const font_sz: i32 = if (menu.is_s2) 13 else 15;
    const val_x: i32 = 342;
    for (base_names, 0..) |label, i| {
        const y: i32 = start_y + @as(i32, @intCast(i)) * step_y;
        context.numberText("{s}{s}", .{ if (menu.setup_row == i) "> " else "  ", context.label(.menu, label, label) }, 170, y, font_sz, .ray_white);
        if (i < 2) {
            context.numberText("{d}%", .{@as(u16, if (i == 0) menu.preferences.music else menu.preferences.effects) * 10}, val_x, y, font_sz, .sky_blue);
        } else {
            const val: []const u8 = switch (i) {
                2 => if (menu.preferences.fullscreen) "Full screen" else "Windowed",
                3 => if (menu.preferences.vsync) "On" else "Off",
                4 => if (menu.preferences.widescreen) "16:9" else "4:3",
                5 => menu.preferences.scaling.label(),
                6 => menu.preferences.refresh_rate.label(),
                7 => menu.shaderLabel(),
                else => menu.preferences.controls.label(),
            };
            context.text(val, val_x, y, font_sz - 1, .sky_blue);
        }
    }
    if (menu.is_s2) {
        const s2_rows = [_]struct { label: []const u8, action: []const u8 }{
            .{ .label = "Castle Name", .action = "Edit" },
            .{ .label = "Army Name", .action = "Edit" },
            .{ .label = "108 Stars", .action = "View" },
        };
        for (s2_rows, 0..) |row, offset| {
            const idx = base_names.len + offset;
            const y: i32 = start_y + @as(i32, @intCast(idx)) * step_y;
            context.numberText("{s}{s}", .{ if (menu.setup_row == idx) "> " else "  ", row.label }, 170, y, font_sz, .ray_white);
            context.text(row.action, val_x, y, font_sz - 1, .gold);
        }
    }
    menuText(context, "Left/Right: change  F8: shader  F9: reload  F10: tune", 164, 336, 11, .ray_white);
    menuText(context, "Changes save separately from your journey.", 170, 355, 12, .light_gray);
}

fn drawFormation(menu: *const pause.State, game: *const field.State, context: *const ui.Context) void {
    const combat = menu.combat.?;
    frame(context, layout.list);
    menuText(context, "Formation", 174, 64, 22, .gold);
    menuText(context, if (menu.phase == .formation) "Choose a position to swap." else "Choose its new position.", 174, 98, 15, .ray_white);
    const rows = context.menuList(174, 134, 27, 18);
    const active_cursor = if (menu.phase == .formation) menu.member else menu.target;
    for (0..game.progress.party.len) |slot| {
        const member = combat.formationMember(slot);
        const row_label = if (slot < 3) "Front" else "Back";
        const color: rl.Color = if (menu.phase == .formation_target and slot == menu.member) .sky_blue else .ray_white;
        rows.rowFmt(slot, active_cursor == slot, "{d} {s}  {s}", .{ slot + 1, row_label, context.memberName(combat.progress.party.at(member)) }, color);
    }
    menuText(context, "Up/Down: position   Enter: select", 174, 318, 14, .light_gray);
}

fn drawEquipment(menu: *const pause.State, game: *const field.State, context: *const ui.Context) void {
    const combat = menu.combat.?;
    const rules = combat.content.systems.?;
    frame(context, layout.detail_344);
    context.numberText("{s}: {s}", .{ context.label(.menu, "Equipment", "Equipment"), context.memberName(combat.progress.party.at(menu.member)) }, 174, 64, 20, .gold);
    const names = [_][]const u8{ "Head", "Body", "Shield", "Accessory 1", "Accessory 2" };
    if (menu.phase == .equipment) {
        const slot_rows = context.menuList(174, 110, 31, 16);
        for (std.enums.values(@TypeOf(menu.equipment_slot)), 0..) |slot, i| {
            const current = combat.characterAt(menu.member).loadout.get(slot);
            const name = if (current) |id| context.label(.item, rules.equipment[id].id, rules.equipment[id].name) else context.label(.menu, "None", "None");
            slot_rows.rowFmt(i, slot == menu.equipment_slot, "{s}: {s}", .{ context.label(.menu, names[i], names[i]), name }, .ray_white);
        }
        menuText(context, "Left/Right: member   Up/Down: slot", 174, 303, 14, .light_gray);
        menuText(context, "Z: select slot   X: back", 174, 331, 14, .light_gray);
        return;
    }
    context.numberText("{s} - choose carried item", .{names[@backingInt(menu.equipment_slot)]}, 174, 99, 16, .gold);
    const item_rows = context.menuList(174, 133, 23, 16);
    if (menu.is_s2) {
        const bag = menu.s2BagItems();
        const start = menu.slot -| 5;
        if (bag.len == 0) menuText(context, "No items", 174, 133, 16, .light_gray);
        for (start..@min(start + 6, bag.len + 1)) |index| {
            const gear = if (index == 0) null else pause.State.s2EquipmentIndex(combat, bag[index - 1]);
            const enabled = if (index == 0) true else if (gear != null) available: {
                combat.checkEquipment(menu.member, menu.equipment_slot, gear) catch break :available false;
                break :available true;
            } else false;
            const label = if (index == 0) context.label(.menu, "Remove", "Remove") else bag[index - 1].name;
            item_rows.row(index - start, index == menu.slot, label, if (enabled) .ray_white else .gray);
        }
        const selected = if (menu.slot == 0 or menu.slot > bag.len) null else pause.State.s2EquipmentIndex(combat, bag[menu.slot - 1]);
        const available = if (menu.slot == 0 or selected != null) checked: {
            combat.checkEquipment(menu.member, menu.equipment_slot, selected) catch break :checked false;
            break :checked true;
        } else false;
        const current = combat.stats(menu.member);
        const next = if (available) combat.previewStatsWithEquipment(menu.member, menu.equipment_slot, selected) else current;
        context.numberText("{s} {d} -> {d}   {s} {d} -> {d}", .{ context.label(.menu, "ATK", "ATK"), current.attack, next.attack, context.label(.menu, "DEF", "DEF"), current.defense, next.defense }, 174, 290, 15, .sky_blue);
        context.numberText("{s} {d} -> {d}   {s} {d} -> {d}", .{ context.label(.menu, "MGC", "MGC"), current.magic, next.magic, context.label(.menu, "SPD", "SPD"), current.speed, next.speed }, 174, 315, 15, .sky_blue);
        menuText(context, "Z: equip/remove   X: back", 174, 350, 14, .light_gray);
        return;
    }
    const inventory = game.progress.party.at(menu.member).inventory;
    const start = menu.slot -| 5;
    for (start..@min(start + 6, inventory.count() + 1)) |index| {
        const gear = if (index == 0) null else combat.gearIndex(inventory.slots[index - 1].?.id);
        const enabled = if (index == 0) true else if (gear != null) available: {
            combat.checkEquipment(menu.member, menu.equipment_slot, gear) catch break :available false;
            break :available true;
        } else false;
        const label = if (index == 0) context.label(.menu, "Remove", "Remove") else stackName(context, inventory.slots[index - 1].?);
        item_rows.row(index - start, index == menu.slot, label, if (enabled) .ray_white else .gray);
    }
    const selected = if (menu.slot == 0) null else combat.gearIndex(inventory.slots[menu.slot - 1].?.id);
    const available = if (menu.slot == 0 or selected != null) checked: {
        combat.checkEquipment(menu.member, menu.equipment_slot, selected) catch break :checked false;
        break :checked true;
    } else false;
    const current = combat.stats(menu.member);
    const next = if (available) combat.previewStatsWithEquipment(menu.member, menu.equipment_slot, selected) else current;
    context.numberText("{s} {d} -> {d}   {s} {d} -> {d}", .{ context.label(.menu, "ATK", "ATK"), current.attack, next.attack, context.label(.menu, "DEF", "DEF"), current.defense, next.defense }, 174, 290, 15, .sky_blue);
    context.numberText("{s} {d} -> {d}   {s} {d} -> {d}", .{ context.label(.menu, "MGC", "MGC"), current.magic, next.magic, context.label(.menu, "SPD", "SPD"), current.speed, next.speed }, 174, 315, 15, .sky_blue);
    menuText(context, "Z: equip/remove   X: back", 174, 350, 14, .light_gray);
}

fn formatMemberRunes(combat: anytype, member: usize, context: *const ui.Context, buf: []u8) []const u8 {
    const ch = combat.characterAt(member);
    const rules = combat.content.systems orelse return context.label(.menu, "None", "None");
    if (!ch.rune_slots.isEmpty()) {
        var pos: usize = 0;
        const pairs = [_]struct { tag: []const u8, idx: ?usize }{
            .{ .tag = "RH:", .idx = ch.rune_slots.right_hand },
            .{ .tag = "LH:", .idx = ch.rune_slots.left_hand },
            .{ .tag = "HD:", .idx = ch.rune_slots.head },
        };
        for (pairs) |pair| if (pair.idx) |ri| if (ri < rules.runes.len) {
            const r = rules.runes[ri];
            const sep: []const u8 = if (pos > 0) " " else "";
            const piece = std.fmt.bufPrint(buf[pos..], "{s}{s}{s}", .{ sep, pair.tag, context.label(.rune, r.id, r.name) }) catch break;
            pos += piece.len;
        };
        if (pos > 0) return buf[0..pos];
    }
    if (combat.primaryOrSlotRune(member)) |r| return context.label(.rune, r.id, r.name);
    return context.label(.menu, "None", "None");
}

fn drawRune(menu: *const pause.State, game: *const field.State, context: *const ui.Context) void {
    const combat = menu.combat.?;
    frame(context, layout.detail_344);
    context.numberText("{s}: {s}", .{ context.label(.menu, "Rune", "Rune"), context.memberName(combat.progress.party.at(menu.member)) }, 174, 64, 20, .gold);
    if (combat.primaryOrSlotRune(menu.member)) |rune| {
        context.numberText("{s}  {s} {d}", .{ context.label(.rune, rune.id, rune.name), context.label(.menu, "MGC", "MGC"), combat.stats(menu.member).magic }, 174, 99, 17, .sky_blue);
        if (menu.is_s2 and combat.characterAt(menu.member).rune_slots.count() > 1) {
            var slot_buf: [96]u8 = undefined;
            context.text(formatMemberRunes(combat, menu.member, context, &slot_buf), 174, 121, 11, .light_gray);
        }
        for (rune.spell_names, rune.spells, 0..) |name, spell, i| {
            const usable = spell != null and combat.content.systems.?.spells[spell.?].allies and combat.content.systems.?.spells[spell.?].field_use and combat.canCast(menu.member, spell.?);
            context.numberText("{s}{s}", .{ if (menu.slot == i) "> " else "  ", name }, 174, 140 + @as(i32, @intCast(i)) * 35, 16, if (usable) .ray_white else .gray);
            context.numberText("{d}/{d}", .{ game.progress.party.at(menu.member).rune_charges[i], game.progress.party.at(menu.member).max_rune_charges[i] }, 427, 140 + @as(i32, @intCast(i)) * 35, 14, .sky_blue);
        }
        menuText(context, "Dimmed: battle-only/unavailable spells.", 174, 310, 12, .light_gray);
        context.text(combat.runeHint(menu.member), 174, 329, 12, .sky_blue);
    } else menuText(context, "No rune equipped.", 174, 128, 18, .ray_white);
    if (!menu.travel_context) context.numberText("{s}Manage: attach / remove", .{if (menu.slot == 4) "> " else "  "}, 174, 282, 16, .gold);
    menuText(context, "Left/Right: member   Enter: use", 174, 353, 14, .light_gray);
    if (menu.phase == .rune_target) {
        if (combat.primaryOrSlotRune(menu.member)) |active_rune| {
            if (menu.slot < active_rune.spells.len) if (active_rune.spells[menu.slot]) |spell_idx| {
                context.window(158, 92, 344, 254);
                const spell = combat.content.systems.?.spells[spell_idx];
                menuText(context, if (spell.group) "All allies" else "Rune target", 174, 108, 20, .gold);
                for (game.progress.party.items(), 0..) |member, i| context.numberText("{s}{s}  {s} {d}/{d}", .{ if (spell.group or menu.target == i) "> " else "  ", context.memberName(member), context.label(.menu, "HP", "HP"), member.hp, member.max_hp }, 174, 144 + @as(i32, @intCast(i)) * 29, 16, .ray_white);
            };
        }
    }
}

fn drawStrength(menu: *const pause.State, game: *const field.State, context: *const ui.Context) void {
    const member = game.progress.party.at(@min(menu.member, game.progress.party.len - 1)).*;
    frame(context, layout.item_panel);
    menuText(context, "Strength", 178, 64, 18, .ray_white);
    context.text(context.memberName(member), 178, 100, 22, .gold);
    context.numberText("{s}  {d} / {d}", .{ context.label(.menu, "HP", "HP"), member.hp, member.max_hp }, 178, 138, 18, .ray_white);
    context.text(@tagName(member.status), 178, 167, 16, .ray_white);
    if (menu.combat) |combat| {
        if (menu.strength_details) {
            const labels = [_][]const u8{ "Head", "Body", "Shield", "Accessory 1", "Accessory 2" };
            for (std.enums.values(@TypeOf(menu.equipment_slot)), 0..) |slot, i| {
                const item = combat.characterAt(menu.member).loadout.get(slot);
                const name = if (item) |id| name: {
                    const eq = combat.content.systems.?.equipment[id];
                    break :name context.label(.item, eq.id, eq.name);
                } else context.label(.menu, "None", "None");
                context.numberText("{s}: {s}", .{ context.label(.menu, labels[i], labels[i]), name }, 178, 195 + @as(i32, @intCast(i)) * 22, 15, .ray_white);
            }
            var rune_buf: [96]u8 = undefined;
            const rune_summary = if (menu.is_s2) formatMemberRunes(combat, menu.member, context, &rune_buf) else if (combat.primaryOrSlotRune(menu.member)) |rune| context.label(.rune, rune.id, rune.name) else context.label(.menu, "None", "None");
            context.numberText("{s}: {s}", .{ context.label(.menu, "Rune", "Rune"), rune_summary }, 178, 309, 14, .sky_blue);
            if (menu.is_s2 and combat.characterAt(menu.member).extra.s2_weapon_rune != .none) {
                context.numberText("Wpn Rune: {s}", .{combat.characterAt(menu.member).extra.s2_weapon_rune.label()}, 178, 330, 13, .gold);
            }
        } else {
            const stats = combat.stats(menu.member);
            context.numberText("{s} {d}    {s} {d}/1000", .{ context.label(.menu, "LV", "Level"), combat.characterAt(menu.member).level, context.label(.menu, "EXP", "EXP"), combat.characterAt(menu.member).experience }, 178, 195, 16, .sky_blue);
            context.numberText("{s} {d}  {s} {d}  {s} {d}", .{ context.label(.menu, "ATK", "ATK"), stats.attack, context.label(.menu, "DEF", "DEF"), stats.defense, context.label(.menu, "SKL", "SKL"), stats.skill }, 178, 222, 16, .ray_white);
            context.numberText("{s} {d}  {s} {d}  {s} {d}", .{ context.label(.menu, "SPD", "SPD"), stats.speed, context.label(.menu, "MGC", "MGC"), stats.magic, context.label(.menu, "LUK", "LUK"), stats.luck }, 178, 248, 16, .ray_white);
            context.numberText("{s} row  /  {s} reach", .{ combat.partyRow(menu.member).label(), combat.weaponRange(menu.member).label() }, 178, 276, 15, .ray_white);
            context.numberText("{s} {s} {d}", .{ combat.weaponName(menu.member), context.label(.menu, "LV", "LV"), combat.characterAt(menu.member).weapon_level }, 178, 303, 15, .gold);
            if (combat.characterAt(menu.member).level == 99) menuText(context, "Maximum level", 178, 329, 14, .light_gray) else context.numberText("Next level: {d} EXP", .{1000 - combat.characterAt(menu.member).experience}, 178, 329, 14, .sky_blue);
        }
    } else {
        menuText(context, "Rune charges", 178, 204, 16, .ray_white);
        for (member.rune_charges, member.max_rune_charges, 0..) |current, maximum, index| context.numberText("{d}: {d}/{d}", .{ index + 1, current, maximum }, 178 + @as(i32, @intCast(index % 2)) * 148, 234 + @as(i32, @intCast(index / 2)) * 27, 16, .ray_white);
        if (!menu.opening_context) menuText(context, if (game.progress.story.village_south_exit_reached) "Village south exit: reached" else "Village south exit: not reached", 178, 294, 12, .ray_white);
    }
    menuText(context, if (menu.combat != null) "Up/Down: details  Left/Right: member" else "Left/Right: member    X: back", 178, 355, 12, .light_gray);
}

fn drawRuneService(menu: *const pause.State, game: *const field.State, context: *const ui.Context) void {
    const combat = menu.combat.?;
    frame(context, layout.wide);
    menuText(context, if (menu.rune_from_menu) "Rune management" else "Rune master", 48, 72, 22, .gold);
    if (menu.phase == .rune_service) {
        var rune_buf: [96]u8 = undefined;
        const rune_summary = if (menu.is_s2) formatMemberRunes(combat, menu.member, context, &rune_buf) else if (combat.primaryOrSlotRune(menu.member)) |rune| context.label(.rune, rune.id, rune.name) else context.label(.menu, "None", "No rune");
        context.numberText("{s}: {s}", .{ context.memberName(combat.progress.party.at(menu.member)), rune_summary }, 48, 121, 17, .ray_white);
        if (combat.partyProfile(menu.member).rune_locked) menuText(context, "Fixed rune", 48, 150, 15, .gold);
        for ([_][]const u8{ "Attach crystal", "Remove rune", "End" }, 0..) |label, index| context.numberText("{s}{s}", .{ if (menu.service_action == index) "> " else "  ", context.label(.menu, label, label) }, 48, 190 + @as(i32, @intCast(index)) * 32, 18, .ray_white);
        menuText(context, "Prototype service: no fee.", 48, 304, 14, .sky_blue);
        menuText(context, "Left/Right: member   Z: choose   X: leave", 48, 334, 14, .light_gray);
    } else if (menu.phase == .rune_attach) {
        context.numberText("Attach to {s}", .{context.memberName(combat.progress.party.at(menu.target))}, 48, 113, 19, .gold);
        if (menu.is_s2) {
            const bag = menu.s2BagItems();
            menuText(context, "Orbs in Party Bag", 48, 144, 16, .ray_white);
            const start = menu.slot -| 5;
            if (bag.len == 0) menuText(context, "No items", 48, 185, 17, .light_gray);
            const slots = combat.characterAt(menu.target).rune_slots;
            const has_open_slot = slots.right_hand == null or slots.left_hand == null or slots.head == null;
            for (start..@min(start + 6, bag.len)) |index| {
                const usable = pause.State.s2RuneIndex(combat, bag[index]) != null and !combat.partyProfile(menu.target).rune_locked and has_open_slot;
                context.numberText("{s}{s}", .{ if (menu.slot == index) "> " else "  ", bag[index].name }, 48, 180 + @as(i32, @intCast(index - start)) * 22, 16, if (usable) .ray_white else .gray);
            }
            menuText(context, "Up/Down: item   Z: select", 48, 334, 14, .light_gray);
            return;
        }
        const inventory = game.progress.party.at(menu.member).inventory;
        context.numberText("Crystals carried by {s}", .{context.memberName(combat.progress.party.at(menu.member))}, 48, 144, 16, .ray_white);
        const start = menu.slot -| 5;
        if (inventory.count() == 0) menuText(context, "No items", 48, 185, 17, .light_gray);
        for (start..@min(start + 6, inventory.count())) |index| {
            const usable = valid: {
                _ = combat.checkRuneAttachment(menu.target, menu.member, index) catch break :valid false;
                break :valid true;
            };
            context.numberText("{s}{s}", .{ if (menu.slot == index) "> " else "  ", stackName(context, inventory.slots[index].?) }, 48, 180 + @as(i32, @intCast(index - start)) * 22, 16, if (usable) .ray_white else .gray);
        }
        menuText(context, "Left/Right: bag   Up/Down: item   Z: select", 48, 334, 14, .light_gray);
    } else {
        context.numberText("{s} {s}'s rune?", .{ if (menu.phase == .confirm_rune_remove) "Remove" else "Change", context.memberName(combat.progress.party.at(menu.target)) }, 48, 131, 19, .ray_white);
        if (menu.phase == .confirm_rune_attach) context.text(if (menu.is_s2) menu.s2_bag_buf[menu.slot].name else stackName(context, game.progress.party.at(menu.member).inventory.slots[menu.slot].?), 48, 180, 18, .gold);
        menuText(context, "No service fee.", 48, 228, 16, .light_gray);
        drawYesNo(context, menu.yes, 48, 288, 20, .ray_white);
    }
}

fn drawBlacksmith(menu: *const pause.State, context: *const ui.Context) void {
    const combat = menu.combat.?;
    const level = combat.characterAt(menu.member).weapon_level;
    frame(context, layout.wide);
    context.numberText("Blacksmith - up to level {d}", .{menu.service_limit}, 48, 72, 21, .gold);
    context.numberText("{s}: {s}", .{ context.memberName(combat.progress.party.at(menu.member)), combat.weaponName(menu.member) }, 48, 120, 20, .ray_white);
    context.numberText("Weapon {s} {d}   {s} {d}", .{ context.label(.menu, "LV", "level"), level, context.label(.menu, "ATK", "ATK"), combat.stats(menu.member).attack }, 48, 163, 18, .ray_white);
    if (combat.sharpenPrice(menu.member, menu.service_limit)) |price| {
        const next = combat.previewStatsWithWeaponLevel(menu.member, level + 1).attack;
        context.numberText("{s} {d} -> {d}   {s} {d} -> {d}", .{ context.label(.menu, "LV", "Level"), level, level + 1, context.label(.menu, "ATK", "ATK"), combat.stats(menu.member).attack, next }, 48, 211, 18, .sky_blue);
        context.numberText("Price: {d} {s}", .{ price, context.label(.menu, "bits", "bits") }, 48, 245, 18, .ray_white);
        if (menu.phase == .confirm_blacksmith) drawYesNo(context, menu.yes, 48, 294, 20, .ray_white);
    } else |_| menuText(context, "I cannot sharpen this weapon further.", 48, 211, 17, .light_gray);
    if (menu.phase == .blacksmith) menuText(context, "Left/Right: member   Z: sharpen   X: leave", 48, 330, 14, .light_gray);
}

fn drawShop(menu: *const pause.State, game: *const field.State, context: *const ui.Context) void {
    frame(context, layout.full);
    if (menu.s2_shop_len > 0) {
        menuText(context, menu.s2_shop_title, 24, 64, 22, .gold);
        if (menu.phase == .shop) {
            const choices = context.menuList(28, 112, 36, 20);
            for ([_][]const u8{ "Buy", "Sell", "End" }, 0..) |label, index| {
                choices.row(index, menu.shop_choice == index, context.label(.menu, label, label), .ray_white);
            }
            context.numberText("Bag {d}/32   Potch: {d}", .{ menu.s2_bag_len, game.progress.money }, 28, 246, 17, .ray_white);
            menuText(context, "Z: choose    X: back", 28, 344, 14, .light_gray);
            return;
        }
        const offers = menu.s2ShopOffers();
        const stock_start = menu.stock_slot -| 2;
        const rows = context.menuList(28, 110, 27, 17);
        for (stock_start..@min(stock_start + 4, offers.len)) |index| {
            const offer = offers[index];
            rows.rowFmt(index - stock_start, index == menu.stock_slot, "{s}  {d} Potch", .{ offer.name, offer.price }, .ray_white);
        }
        context.numberText("Bag {d}/32   Potch: {d}", .{ menu.s2_bag_len, game.progress.money }, 28, 234, 17, .gold);
        if (menu.phase == .confirm_buy) {
            const offer = offers[menu.stock_slot];
            context.numberText("Buy {s} ({d} Potch)?", .{ offer.name, offer.price }, 28, 269, 17, .ray_white);
            drawYesNo(context, menu.yes, 40, 311, 20, .ray_white);
        } else menuText(context, "Up/Down: item   Z: buy   X: back", 28, 307, 14, .light_gray);
        return;
    }
    menuText(context, "Item Shop", 24, 64, 22, .gold);
    if (menu.phase == .shop) {
        const choices = context.menuList(28, 112, 36, 20);
        for ([_][]const u8{ "Buy", "Sell", "End" }, 0..) |label, index| {
            choices.row(index, menu.shop_choice == index, context.label(.menu, label, label), .ray_white);
        }
        menuText(context, "Supplies and rune crystals available.", 28, 246, 17, .ray_white);
        menuText(context, "Nine inventory slots per member.", 28, 276, 15, .light_gray);
        menuText(context, "Z: choose    X: back", 28, 344, 14, .light_gray);
        return;
    }
    const member = game.progress.party.at(menu.member).*;
    const rules = game.item_rules.?;
    const stock = menu.shopStock(rules);
    const stock_start = menu.stock_slot -| 2;
    const rows = context.menuList(28, 110, 27, 17);
    for (stock_start..@min(stock_start + 3, stock.len)) |index| {
        const id = stock[index];
        const item = rules.offerGood(id).?;
        const currency = context.label(.menu, "bits", "bits");
        const item_label = context.label(.item, @tagName(id), item.name);
        if (item.uses > 0) {
            rows.rowFmt(index - stock_start, index == menu.stock_slot, "{s}  {d} {s} / {d} uses", .{ item_label, item.price, currency, item.uses }, .ray_white);
        } else {
            rows.rowFmt(index - stock_start, index == menu.stock_slot, "{s}  {d} {s}", .{ item_label, item.price, currency }, .ray_white);
        }
    }
    context.text(context.memberName(member), 28, 204, 20, .gold);
    context.numberText("Inventory {d}/9", .{member.inventory.count()}, 28, 234, 17, .ray_white);
    if (menu.phase == .confirm_buy) {
        context.numberText("Buy {s} for this member?", .{context.label(.item, @tagName(stock[menu.stock_slot]), stock[menu.stock_slot].name())}, 28, 269, 17, .ray_white);
        drawYesNo(context, menu.yes, 40, 311, 20, .ray_white);
    } else menuText(context, "Up/Down: item   Left/Right: member   Z: buy", 28, 307, 14, .light_gray);
}

fn drawSharedItems(shared_items: []const ?[]const u8, context: *const ui.Context) void {
    frame(context, layout.detail_344);
    menuText(context, "Shared items", 174, 64, 18, .gold);
    for (shared_items, 0..) |slot, index| {
        const name = slot orelse break;
        context.text(name, 190, 102 + @as(i32, @intCast(index)) * 25, 15, .ray_white);
    }
    menuText(context, "Left/Right  Switch inventory", 174, 351, 14, .light_gray);
}

fn drawItems(menu: *const pause.State, game: *const field.State, shared_items: []const ?[]const u8, context: *const ui.Context) void {
    frame(context, layout.detail_344);
    if (menu.is_s2 or (menu.s2_shop_len > 0 and (menu.phase == .sell_items or menu.phase == .confirm_sell))) {
        const bag = menu.s2BagItems();
        context.numberText("Party Bag   {d}/32", .{bag.len}, 174, 64, 18, .gold);
        if (bag.len == 0) menuText(context, "No items", 180, 110, 18, .light_gray);
        const start = menu.slot -| 4;
        for (start..@min(start + 8, bag.len)) |index| {
            const y = 102 + @as(i32, @intCast(index - start)) * 25;
            if (index == menu.slot) menuText(context, ">", 170, y, 17, .ray_white);
            if (menu.phase == .sell_items or menu.phase == .confirm_sell) {
                context.numberText("{s}  {d} Potch", .{ bag[index].name, @max(@as(u32, 1), bag[index].price / 2) }, 190, y, 15, .ray_white);
            } else {
                context.text(bag[index].name, 190, y, 15, .ray_white);
            }
        }
        menuText(context, if (menu.phase == .sell_items or menu.phase == .confirm_sell) "Up/Down: item   Z: sell" else "Up/Down: item   Z: item actions", 174, 351, 14, .light_gray);
        if (menu.phase == .sell_items and bag.len > 0) {
            const offer = @max(@as(u32, 1), bag[menu.slot].price / 2);
            context.numberText("Offer: {d} Potch", .{offer}, 174, 323, 15, .gold);
        }
        if (menu.phase == .confirm_sell and bag.len > 0) {
            context.window(158, 122, 344, 180);
            menuText(context, "Sell this item?", 174, 140, 19, .gold);
            context.text(bag[menu.slot].name, 174, 178, 17, .ray_white);
            const offer = @max(@as(u32, 1), bag[menu.slot].price / 2);
            context.numberText("{d} Potch   {s}{s}   {s}{s}", .{ offer, if (menu.yes) "> " else "  ", context.label(.menu, "Yes", "Yes"), if (!menu.yes) "> " else "  ", context.label(.menu, "No", "No") }, 174, 237, 18, .ray_white);
        }
        if (menu.phase == .item_action and menu.slot < bag.len) {
            context.window(158, 92, 344, 254);
            context.text(bag[menu.slot].name, 174, 108, 20, .gold);
            for ([_][]const u8{ "Use", "Give", "Discard" }, 0..) |label, index| context.numberText("{s}{s}", .{ if (menu.item_action == index) "> " else "  ", context.label(.menu, label, label) }, 174, 156 + @as(i32, @intCast(index)) * 34, 18, .ray_white);
        }
        if (menu.phase == .confirm_discard and menu.slot < bag.len) {
            context.window(158, 122, 344, 180);
            menuText(context, "Discard this item?", 174, 140, 19, .gold);
            context.text(bag[menu.slot].name, 174, 178, 17, .ray_white);
            drawYesNo(context, menu.yes, 174, 237, 20, .ray_white);
        }
        if (menu.phase == .item_target and menu.slot < bag.len) {
            context.window(158, 92, 344, 254);
            context.numberText("Use {s} on:", .{bag[menu.slot].name}, 174, 108, 19, .gold);
            for (game.progress.party.items(), 0..) |target, index| {
                const y = 144 + @as(i32, @intCast(index)) * 29;
                if (index == menu.target) menuText(context, ">", 170, y, 17, .ray_white);
                context.numberText("{s}  {s} {d}/{d}", .{ context.memberName(target), context.label(.menu, "HP", "HP"), target.hp, target.max_hp }, 190, y, 16, .ray_white);
            }
        }
        return;
    }
    const member = game.progress.party.at(menu.member).*;
    context.numberText("{s}    {d}/9", .{ context.memberName(member), member.inventory.count() }, 174, 64, 18, .gold);
    if (member.inventory.count() == 0) menuText(context, "No items", 180, 110, 18, .light_gray);
    for (member.inventory.slots, 0..) |slot, index| {
        const item = slot orelse break;
        const y = 102 + @as(i32, @intCast(index)) * 25;
        if (index == menu.slot) menuText(context, ">", 170, y, 17, .ray_white);
        if (item.uses > 0) context.numberText("{s}  {d} uses", .{ stackName(context, item), item.uses }, 190, y, 15, .ray_white) else context.text(stackName(context, item), 190, y, 15, .ray_white);
    }
    context.text(if (menu.phase == .items and shared_items.len != 0 and shared_items[0] != null)
        "Left/Right  Member or shared items"
    else if (menu.phase == .sell_items or menu.phase == .confirm_sell)
        "Left/Right: member    Z: sell"
    else if (menu.combat == null)
        "Left/Right: member    Z: use"
    else
        "Left/Right: member    Z: item actions", 174, 351, 14, .light_gray);
    if (menu.phase == .sell_items and member.inventory.count() > 0) {
        const price = (if (menu.shop_allow_equipment) game.progress.shopSalePrice(game.item_rules.?, menu.member, menu.slot) else game.progress.salePrice(game.item_rules.?, menu.member, menu.slot)) catch 0;
        if (price > 0) context.numberText("Offer: {d} bits for this bundle", .{price}, 174, 323, 15, .gold) else menuText(context, "This item cannot be sold here.", 174, 323, 15, .light_gray);
    }
    if (menu.phase == .confirm_sell) {
        context.window(158, 122, 344, 180);
        menuText(context, "Sell this item bundle?", 174, 140, 19, .gold);
        context.text(stackName(context, member.inventory.slots[menu.slot].?), 174, 178, 17, .ray_white);
        const price = (if (menu.shop_allow_equipment) game.progress.shopSalePrice(game.item_rules.?, menu.member, menu.slot) else game.progress.salePrice(game.item_rules.?, menu.member, menu.slot)) catch 0;
        context.numberText("{d} {s}   {s}{s}   {s}{s}", .{ price, context.label(.menu, "bits", "bits"), if (menu.yes) "> " else "  ", context.label(.menu, "Yes", "Yes"), if (!menu.yes) "> " else "  ", context.label(.menu, "No", "No") }, 174, 237, 18, .ray_white);
    }
    if (menu.phase == .item_action) {
        context.window(158, 92, 344, 254);
        context.text(stackName(context, member.inventory.slots[menu.slot].?), 174, 108, 20, .gold);
        for ([_][]const u8{ "Use", "Give", "Discard" }, 0..) |label, index| context.numberText("{s}{s}", .{ if (menu.item_action == index) "> " else "  ", context.label(.menu, label, label) }, 174, 156 + @as(i32, @intCast(index)) * 34, 18, .ray_white);
    }
    if (menu.phase == .confirm_discard) {
        context.window(158, 122, 344, 180);
        menuText(context, "Discard this item?", 174, 140, 19, .gold);
        context.text(stackName(context, member.inventory.slots[menu.slot].?), 174, 178, 17, .ray_white);
        drawYesNo(context, menu.yes, 174, 237, 20, .ray_white);
    }
    if (menu.phase == .confirm_weapon_piece) {
        context.window(158, 122, 344, 180);
        menuText(context, "Replace this weapon's rune?", 174, 140, 19, .gold);
        menuText(context, "Existing pieces will be lost.", 174, 178, 17, .ray_white);
        drawYesNo(context, menu.yes, 174, 237, 20, .ray_white);
    }
    if (menu.phase == .item_target or menu.phase == .item_transfer) {
        context.window(158, 92, 344, 254);
        if (menu.phase == .item_transfer) menuText(context, "Give item to:", 174, 108, 19, .gold) else context.numberText("Use {s} on:", .{stackName(context, member.inventory.slots[menu.slot].?)}, 174, 108, 19, .gold);
        for (game.progress.party.items(), 0..) |target, index| {
            const y = 144 + @as(i32, @intCast(index)) * 29;
            if (index == menu.target) menuText(context, ">", 170, y, 17, .ray_white);
            context.numberText("{s}  {s} {d}/{d}", .{ context.memberName(target), context.label(.menu, "HP", "HP"), target.hp, target.max_hp }, 190, y, 16, .ray_white);
        }
    }
}

fn drawConfirmNewGame(menu: *const pause.State, context: *const ui.Context) void {
    frame(context, layout.new_game);
    menuText(context, "Start a New Game?", 96, 146, 18, .gold);
    menuText(context, "Route, story, roster, inventory and money reset.", 96, 178, 14, .light_gray);
    menuText(context, "Save slots are kept.", 96, 199, 14, .light_gray);
    context.numberText("{s}{s}", .{ if (menu.yes) "> " else "  ", context.label(.menu, "Yes", "Yes") }, 110, 241, 18, .ray_white);
    context.numberText("{s}{s}", .{ if (!menu.yes) "> " else "  ", context.label(.menu, "No", "No") }, 110, 271, 18, .ray_white);
}

fn drawConfirmSaveLoad(menu: *const pause.State, context: *const ui.Context) void {
    frame(context, layout.confirm);
    context.numberText("{s} progress {s} Slot {d}?", .{ if (menu.phase == .confirm_save) "Save" else "Load", if (menu.phase == .confirm_save) "to" else "from", if (menu.combat != null or menu.opening_context) menu.save_slot + 1 else 1 }, 96, 154, 17, .ray_white);
    menuText(context, if (menu.phase == .confirm_save) "The existing save will be replaced." else "Unsaved progress will be replaced.", 96, 187, 14, .light_gray);
    context.numberText("{s}{s}", .{ if (menu.yes) "> " else "  ", context.label(.menu, "Yes", "Yes") }, 110, 231, 18, .ray_white);
    context.numberText("{s}{s}", .{ if (!menu.yes) "> " else "  ", context.label(.menu, "No", "No") }, 110, 261, 18, .ray_white);
}

fn drawNotice(menu: *const pause.State, context: *const ui.Context) void {
    context.window(56, 150, 400, 130);
    context.text(menu.message, 74, 174, 17, .ray_white);
    menuText(context, "Z/Enter: continue", 74, 249, 12, .light_gray);
}

pub fn draw(menu: *const pause.State, game: *const field.State, room: field.Room, shared_items: []const ?[]const u8, context: *const ui.Context) void {
    rl.clearBackground(.{ .r = 3, .g = 8, .b = 34, .a = 255 });
    if (menu.phase == .jukebox) return drawJukebox(menu, context);
    if (menu.phase == .sound_theme) return drawSoundTheme(menu, game, context);
    if (menu.phase == .window_style or menu.phase == .window_color) return drawWindowAppearance(menu, context);
    if (menu.phase == .library or menu.phase == .library_reading) return drawLibrary(menu, game, context);
    if (menu.tablet_view) |*view| return drawTablet(view, game, context);
    drawPauseBackdrop(menu, game, room, context);
    switch (menu.phase) {
        .closed, .root, .tablet, .library, .library_reading, .window_style, .window_color, .sound_theme, .jukebox => {},
        .bathhouse, .bath => drawBathhouse(menu, context),
        .appraisal, .confirm_appraisal, .appraisal_notice => drawAppraisal(menu, game, context),
        .storage => drawStorage(menu, context),
        .storage_items, .confirm_storage, .storage_notice => drawStorageItems(menu, game, context),
        .save_slots, .load_slots => drawSaveSlots(menu, context),
        .name_save => drawNameSave(menu, context),
        .setup => drawSetup(menu, context),
        .formation, .formation_target => drawFormation(menu, game, context),
        .equipment, .equipment_items => drawEquipment(menu, game, context),
        .rune, .rune_target => drawRune(menu, game, context),
        .strength => drawStrength(menu, game, context),
        .rune_service, .rune_attach, .confirm_rune_attach, .confirm_rune_remove => drawRuneService(menu, game, context),
        .blacksmith, .confirm_blacksmith => drawBlacksmith(menu, context),
        .shop, .buy_member, .confirm_buy => drawShop(menu, game, context),
        .shared_items => drawSharedItems(shared_items, context),
        .items, .item_action, .item_target, .item_transfer, .confirm_discard, .confirm_weapon_piece, .sell_items, .confirm_sell => drawItems(menu, game, shared_items, context),
        .confirm_new_game => drawConfirmNewGame(menu, context),
        .confirm_save, .confirm_load => drawConfirmSaveLoad(menu, context),
        .notice, .item_notice, .shop_notice, .character_notice => drawNotice(menu, context),
    }
}
