//! Extract native executable UI, menu, battle, storage, duel, and war labels
//! directly from localized PS1 Suikoden I discs (`MAIN.EXE`, `AZUKARI.BIN`,
//! `PAN_TEO.BIN`, `WAR_GARA.BIN`) and emit `field/localization.zon`
//! (`suikoden-translation/2`) bound to `battle/field_events.zon`.
//!
//! English discs (NA 1.1, NA 1.0, Asia, clean PAL) emit nothing so their
//! packages remain unchanged.
const std = @import("std");
const catalog = @import("catalog.zig");
const cli_paths = @import("cli_paths.zig");
const disc = @import("disc.zig");
const field_events = @import("field_events");
const jp = @import("japanese_text.zig");
const mips = @import("war_source.zig");
const ps1 = @import("ps1_release.zig");
const text = @import("text.zig");
const zon_fmt = @import("zon_fmt.zig");

const Translation = field_events.Translation;
const Label = @typeInfo(@FieldType(Translation, "labels")).pointer.child;
const Domain = @FieldType(Label, "domain");

const boot_base: u32 = 0x80010000;
const overlay_base: u32 = 0x80080000;
const azukari_path = "DATA/03_SHIRO/AZUKARI.BIN";
const duel_path = "DATA/12_IKKI/PAN_TEO.BIN";
const war_path = "DATA/16_WAR/WAR_GARA.BIN";

const Builder = struct {
    allocator: std.mem.Allocator,
    items: std.ArrayList(Label) = .empty,

    fn add(self: *Builder, domain: Domain, key: []const u8, value: []const u8) !void {
        const trimmed = std.mem.trim(u8, value, " \r\t");
        if (trimmed.len == 0) return error.EmptyUiLabel;
        if (!std.unicode.utf8ValidateSlice(trimmed)) return error.InvalidUiLabelUtf8;
        for (self.items.items) |existing| {
            if (existing.domain == domain and std.mem.eql(u8, existing.key, key)) return;
        }
        try self.items.append(self.allocator, .{
            .domain = domain,
            .key = key,
            .text = try self.allocator.dupe(u8, trimmed),
        });
    }

    fn finish(self: *Builder) ![]const Label {
        const out = try self.items.toOwnedSlice(self.allocator);
        std.mem.sort(Label, out, {}, Label.order);
        return out;
    }
};

fn readDiscFile(io: std.Io, allocator: std.mem.Allocator, image: *disc.Image, entries: []const catalog.CatalogEntry, path: []const u8) ![]u8 {
    const entry = try catalog.findEntry(entries, path);
    return try image.extract(io, allocator, entry.lba, entry.size);
}

fn cStringSlice(buf: []const u8, off: usize) ![]const u8 {
    if (off >= buf.len) return error.UiLabelOffsetOutOfBounds;
    const end = std.mem.indexOfScalarPos(u8, buf, off, 0) orelse return error.UnterminatedUiLabel;
    return buf[off..end];
}

fn u16StringSlice(buf: []const u8, off: usize, limit_opt: ?usize) ![]const u8 {
    if (off >= buf.len) return error.UiLabelOffsetOutOfBounds;
    const limit = if (limit_opt) |l| @min(l, buf.len) else buf.len;
    var pos = off;
    while (pos + 2 <= limit) : (pos += 2) {
        if (buf[pos] == 0 and buf[pos + 1] == 0) break;
    }
    return buf[off..pos];
}

fn decodePalAt(allocator: std.mem.Allocator, buf: []const u8, base: u32, va: u32) ![]const u8 {
    const off = try catalog.toOffset(base, va, buf.len);
    const raw = try cStringSlice(buf, off);
    return try text.decodeText(allocator, raw, 0);
}

fn decodePalBootAt(allocator: std.mem.Allocator, boot_body: []const u8, va: u32) ![]const u8 {
    const off = try catalog.toOffset(boot_base, va, boot_body.len);
    const raw = try cStringSlice(boot_body, off);
    if (text.active_pal_translation == .german) {
        // German SLES_005.27 uses its own 16-entry 3-byte DTE table at 0x800562BC
        // (hook at 0x80056334: bytes 0x90..0x9F expand to 2 bytes terminated by 0xFF),
        // separate from MAIN.EXE's dictionary at 0x80167E08.
        const dte_off = try catalog.toOffset(boot_base, 0x800562BC, boot_body.len);
        var expanded: std.ArrayList(u8) = .empty;
        for (raw) |byte| {
            if (byte >= 0x90 and byte <= 0x9F) {
                const entry_off = dte_off + @as(usize, byte - 0x90) * 3;
                if (entry_off + 3 > boot_body.len or boot_body[entry_off + 2] != 0xFF) return error.InvalidBootDteTable;
                try expanded.appendSlice(allocator, boot_body[entry_off .. entry_off + 2]);
            } else {
                try expanded.append(allocator, byte);
            }
        }
        return try text.decodeText(allocator, expanded.items, 0);
    }
    return try text.decodeText(allocator, raw, 0);
}

fn decodePalTable(allocator: std.mem.Allocator, buf: []const u8, base: u32, table_va: u32, comptime count: usize) ![count][]const u8 {
    var out: [count][]const u8 = undefined;
    for (0..count) |i| {
        const ptr = try catalog.vword(buf, base, table_va + @as(u32, @intCast(i * 4)));
        out[i] = try decodePalAt(allocator, buf, base, ptr);
    }
    return out;
}

fn decodeJpAt(allocator: std.mem.Allocator, buf: []const u8, base: u32, va: u32, next_va: ?u32) ![]const u8 {
    const off = try catalog.toOffset(base, va, buf.len);
    const limit_opt: ?usize = if (next_va) |nv| blk: {
        if (nv > va and nv - va <= 64) {
            break :blk try catalog.toOffset(base, nv, buf.len);
        }
        break :blk null;
    } else null;
    const raw = try u16StringSlice(buf, off, limit_opt);
    const terminated = try std.mem.concat(allocator, u8, &.{ raw, &.{ 0, 0 } });
    defer allocator.free(terminated);
    return try jp.decode(allocator, terminated, .little_endian_u16);
}

fn decodeJpTable(allocator: std.mem.Allocator, buf: []const u8, base: u32, table_va: u32, comptime count: usize) ![count][]const u8 {
    var ptrs: [count]u32 = undefined;
    for (0..count) |i| {
        ptrs[i] = try catalog.vword(buf, base, table_va + @as(u32, @intCast(i * 4)));
    }
    var out: [count][]const u8 = undefined;
    for (0..count) |i| {
        const next_ptr: ?u32 = if (i + 1 < count) ptrs[i + 1] else null;
        out[i] = try decodeJpAt(allocator, buf, base, ptrs[i], next_ptr);
    }
    return out;
}

fn splitLines(comptime count: usize, s: []const u8) ![count][]const u8 {
    var out: [count][]const u8 = undefined;
    var it = std.mem.splitScalar(u8, s, '\n');
    for (0..count) |i| {
        out[i] = it.next() orelse return error.UnexpectedUiLabelLineCount;
    }
    if (it.next() != null) return error.UnexpectedUiLabelLineCount;
    return out;
}

fn splitSpacePair(s: []const u8) ![2][]const u8 {
    const trimmed = std.mem.trim(u8, s, " ");
    const idx = std.mem.indexOfScalar(u8, trimmed, ' ') orelse return error.UnexpectedUiLabelPair;
    return .{
        std.mem.trim(u8, trimmed[0..idx], " "),
        std.mem.trim(u8, trimmed[idx + 1 ..], " "),
    };
}

fn singleLine(allocator: std.mem.Allocator, s: []const u8) ![]const u8 {
    const trimmed = std.mem.trim(u8, s, " \r\t\n");
    var out: std.ArrayList(u8) = .empty;
    var prev_space = false;
    for (trimmed) |ch| {
        if (ch == '\n' or ch == '\r' or ch == '\t') {
            if (!prev_space and out.items.len > 0) try out.append(allocator, ' ');
            prev_space = true;
        } else if (ch == ' ') {
            if (!prev_space) try out.append(allocator, ' ');
            prev_space = true;
        } else {
            try out.append(allocator, ch);
            prev_space = false;
        }
    }
    return try out.toOwnedSlice(allocator);
}

fn splitCodepoints(comptime count: usize, s: []const u8) ![count][]const u8 {
    var out: [count][]const u8 = undefined;
    var view = try std.unicode.Utf8View.init(s);
    var it = view.iterator();
    for (0..count) |i| {
        out[i] = it.nextCodepointSlice() orelse return error.UnexpectedUiLabelLength;
    }
    if (it.nextCodepointSlice() != null) return error.UnexpectedUiLabelLength;
    return out;
}

fn collectJapanese(
    allocator: std.mem.Allocator,
    boot_body: []const u8,
    main_body: []const u8,
    azukari: []const u8,
    duel: []const u8,
    war: []const u8,
    id: ps1.Id,
) ![]const Label {
    const main_delta: u32 = if (id == .japan_original) 0x34FC else 0;
    const boot_delta: u32 = if (id == .japan_original) 0x3550 else 0;
    var b: Builder = .{ .allocator = allocator };

    // Title menu and name-entry confirm (BOOT).
    const title_lines = try splitLines(2, try decodeJpAt(allocator, boot_body, boot_base, 0x80040A0C + boot_delta, null));
    try b.add(.menu, "New game", title_lines[0]);
    try b.add(.menu, "New Game", title_lines[0]);
    try b.add(.menu, "Continue game", title_lines[1]);
    try b.add(.menu, "Continue", title_lines[1]);
    try b.add(.menu, "START", try decodeJpAt(allocator, boot_body, boot_base, 0x80040534 + boot_delta, null));

    // Pause menu: 3 two-column rows ("道具 強さ", "紋章 隊列", "装備 設定").
    const pause_rows = try decodeJpTable(allocator, main_body, catalog.main_base, 0x8016C6F0 + main_delta, 3);
    const r0 = try splitSpacePair(pause_rows[0]);
    const r1 = try splitSpacePair(pause_rows[1]);
    const r2 = try splitSpacePair(pause_rows[2]);
    try b.add(.menu, "item", r0[0]);
    try b.add(.menu, "strength", r0[1]);
    try b.add(.menu, "Strength", r0[1]);
    try b.add(.menu, "rune", r1[0]);
    try b.add(.menu, "Rune", r1[0]);
    try b.add(.menu, "formation", r1[1]);
    try b.add(.menu, "Formation", r1[1]);
    try b.add(.menu, "equipment", r2[0]);
    try b.add(.menu, "Equipment", r2[0]);
    try b.add(.menu, "setup", r2[1]);
    try b.add(.menu, "Setup", r2[1]);
    try b.add(.menu, "Shared items", try decodeJpAt(allocator, main_body, catalog.main_base, 0x8016C748 + main_delta, null));

    // Item actions: Use, Give, Discard.
    const item_act = try decodeJpTable(allocator, main_body, catalog.main_base, 0x8016C724 + main_delta, 3);
    try b.add(.menu, "Use", item_act[0]);
    try b.add(.menu, "Give", item_act[1]);
    try b.add(.menu, "Discard", item_act[2]);

    // Yes / No confirmations.
    const yes_no = try decodeJpTable(allocator, main_body, catalog.main_base, 0x8016C740 + main_delta, 2);
    try b.add(.menu, "Yes", yes_no[0]);
    try b.add(.menu, "No", yes_no[1]);

    // Equipment slot names.
    const equip = try decodeJpTable(allocator, main_body, catalog.main_base, 0x8016C8CC + main_delta, 5);
    try b.add(.menu, "Head", equip[0]);
    try b.add(.menu, "Body", equip[1]);
    try b.add(.menu, "Shield", equip[2]);
    try b.add(.menu, "Accessory 1", equip[3]);
    try b.add(.menu, "Accessory 2", equip[4]);
    try b.add(.menu, "None", try decodeJpAt(allocator, main_body, catalog.main_base, 0x8016C8E0 + main_delta, null));

    // Six stat abbreviations ("力技守速魔運") + attack kanji + currency unit.
    const stats6 = try splitCodepoints(6, try decodeJpAt(allocator, main_body, catalog.main_base, 0x8016C8FC + main_delta, null));
    try b.add(.menu, "PWR", stats6[0]);
    try b.add(.menu, "SKL", stats6[1]);
    try b.add(.menu, "DEF", stats6[2]);
    try b.add(.menu, "SPD", stats6[3]);
    try b.add(.menu, "MGC", stats6[4]);
    try b.add(.menu, "LUK", stats6[5]);
    const atk_str = try decodeJpAt(allocator, main_body, catalog.main_base, 0x8016CF7C + main_delta, null);
    const atk_view = try std.unicode.Utf8View.init(atk_str);
    var atk_it = atk_view.iterator();
    if (atk_it.nextCodepointSlice()) |atk_kanji| try b.add(.menu, "ATK", atk_kanji);
    try b.add(.menu, "bits", try decodeJpAt(allocator, main_body, catalog.main_base, 0x8016DBA8 + main_delta, null));

    // Item overload prompt and actions.
    const overload = try decodeJpTable(allocator, main_body, catalog.main_base, 0x8016D268 + main_delta, 12);
    try b.add(.menu, "Overloaded", overload[0]);
    try b.add(.menu, "Gave up on", overload[2]);
    try b.add(.menu, "Choose item to discard", overload[3]);
    try b.add(.menu, "You're already equipped.", overload[4]);
    try b.add(.menu, "Drop", overload[8]);
    try b.add(.menu, "Do not drop", overload[9]);
    try b.add(.menu, "Give up", overload[10]);
    try b.add(.menu, "Don't give up", overload[11]);

    // Battle outcome / bribe / escape notices.
    try b.add(.menu, "Obtained", try decodeJpAt(allocator, main_body, catalog.main_base, 0x8016DBB0 + main_delta, null));
    try b.add(.menu, "Escape blocked", try decodeJpAt(allocator, main_body, catalog.main_base, 0x8016DC34 + main_delta, null));
    try b.add(.menu, "Paid", try decodeJpAt(allocator, main_body, catalog.main_base, 0x8016DC48 + main_delta, null));
    try b.add(.menu, "You failed to make a deal", try decodeJpAt(allocator, main_body, catalog.main_base, 0x8016DC64 + main_delta, null));

    // Shop actions.
    const shop = try decodeJpTable(allocator, main_body, catalog.main_base, 0x8016CDC8 + main_delta, 3);
    try b.add(.menu, "Buy", shop[0]);
    try b.add(.menu, "Sell", shop[1]);
    try b.add(.menu, "End", shop[2]);

    // Blacksmith actions.
    const smith = try decodeJpTable(allocator, main_body, catalog.main_base, 0x8016CF20 + main_delta, 3);
    try b.add(.menu, "Sharpen", smith[0]);
    try b.add(.menu, "Rune fragment", smith[1]);

    // Rune master actions.
    const rune_m = try decodeJpTable(allocator, main_body, catalog.main_base, 0x8016D07C + main_delta, 3);
    try b.add(.menu, "Attach crystal", rune_m[0]);
    try b.add(.menu, "Remove rune", rune_m[1]);
    try b.add(.menu, "Remove", rune_m[1]);

    // Appraiser actions.
    const appr = try decodeJpTable(allocator, main_body, catalog.main_base, 0x8016D144 + main_delta, 3);
    try b.add(.menu, "Appraise", appr[0]);

    // Battle party menu.
    const b_party = try decodeJpTable(allocator, main_body, catalog.main_base, 0x8016E780 + main_delta, 4);
    try b.add(.menu, "Fight", b_party[0]);
    try b.add(.menu, "Run", b_party[1]);
    try b.add(.menu, "Bribe", b_party[2]);
    try b.add(.menu, "Free Will", b_party[3]);
    try b.add(.menu, "Let go", try decodeJpAt(allocator, main_body, catalog.main_base, 0x8016DC7C + main_delta, null));

    // Battle command picker.
    const b_cmds = try decodeJpTable(allocator, main_body, catalog.main_base, 0x8016E7D0 + main_delta, 5);
    try b.add(.menu, "Attack", b_cmds[0]);
    try b.add(.menu, "Defend", b_cmds[1]);
    try b.add(.menu, "Rune", b_cmds[2]);
    try b.add(.menu, "Item", b_cmds[3]);
    try b.add(.menu, "Unite", b_cmds[4]);

    // Storage (AZUKARI.BIN).
    const azu_table: u32 = if (id == .japan_original) overlay_base + 0x57A4 else overlay_base + 0x52E8;
    const azu = try decodeJpTable(allocator, azukari, overlay_base, azu_table, 4);
    try b.add(.menu, "Deposit", azu[0]);
    try b.add(.menu, "Withdraw", azu[1]);

    // Duel commands (PAN_TEO.BIN).
    const duel_table: u32 = if (id == .japan_original) overlay_base + 0xA464 else overlay_base + 0xA5FC;
    const duel_cmds = try decodeJpTable(allocator, duel, overlay_base, duel_table, 3);
    try b.add(.duel, "Attack", duel_cmds[0]);
    try b.add(.duel, "Defend", duel_cmds[1]);
    try b.add(.duel, "Desperate Attack", duel_cmds[2]);

    // War commands and faction names (WAR_GARA.BIN).
    const war_cmd_base: u32 = if (id == .japan_original) overlay_base + 0x16060 else overlay_base + 0x16A40;
    try b.add(.war, "charge", try decodeJpAt(allocator, war, overlay_base, war_cmd_base + 0x00, null));
    try b.add(.war, "bow", try decodeJpAt(allocator, war, overlay_base, war_cmd_base + 0x08, null));
    try b.add(.war, "magic", try decodeJpAt(allocator, war, overlay_base, war_cmd_base + 0x10, null));
    try b.add(.war, "special", try decodeJpAt(allocator, war, overlay_base, war_cmd_base + 0x18, null));
    const war_lib_va: u32 = if (id == .japan_original) overlay_base + 0x1A688 else overlay_base + 0x1B068;
    try b.add(.war, "Liberation Army", try decodeJpAt(allocator, war, overlay_base, war_lib_va, null));
    try b.add(.war, "Imperial Army", try decodeJpAt(allocator, war, overlay_base, war_lib_va + 8, null));

    return b.finish();
}

fn palMipsString(allocator: std.mem.Allocator, main_body: []const u8, insn_va: u32) ![]const u8 {
    const off = try catalog.toOffset(catalog.main_base, insn_va, main_body.len);
    const target_va = try mips.address(main_body, off);
    return decodePalAt(allocator, main_body, catalog.main_base, target_va);
}

fn collectPalLocalized(
    allocator: std.mem.Allocator,
    boot_body: []const u8,
    main_body: []const u8,
    azukari: []const u8,
    duel: []const u8,
    war: []const u8,
    id: ps1.Id,
) ![]const Label {
    const layout = try ps1.MainLayout.forRelease(id);
    var b: Builder = .{ .allocator = allocator };

    // Title menu and name-entry confirm (SLES_005.27 / SLUS_002.92).
    const boot_title_va: u32 = switch (id) {
        .europe => 0x80042B48,
        .north_america_1_1 => 0x80042490,
        .north_america_1_0 => 0x800459CC,
        else => return error.UnsupportedWesternLabelRelease,
    };
    const title_lines = try splitLines(2, try decodePalBootAt(allocator, boot_body, boot_title_va));
    try b.add(.menu, "New game", title_lines[0]);
    try b.add(.menu, "New Game", title_lines[0]);
    try b.add(.menu, "Continue game", title_lines[1]);
    try b.add(.menu, "Continue", title_lines[1]);
    const name_footer = try splitLines(3, try decodePalBootAt(allocator, boot_body, boot_title_va - 0x40F));
    try b.add(.menu, "START", name_footer[2]);

    // Pause menu (6 pointers).
    const pause = try decodePalTable(allocator, main_body, catalog.main_base, layout.data(0x8016A734), 6);
    try b.add(.menu, "item", pause[0]);
    try b.add(.menu, "strength", pause[1]);
    try b.add(.menu, "Strength", pause[1]);
    try b.add(.menu, "rune", pause[2]);
    try b.add(.menu, "formation", pause[3]);
    try b.add(.menu, "Formation", pause[3]);
    try b.add(.menu, "equipment", pause[4]);
    try b.add(.menu, "Equipment", pause[4]);
    try b.add(.menu, "setup", pause[5]);
    try b.add(.menu, "Setup", pause[5]);

    // Item actions: Use, Give, Discard.
    const item_act = try decodePalTable(allocator, main_body, catalog.main_base, layout.data(0x8016A770), 3);
    try b.add(.menu, "Use", item_act[0]);
    try b.add(.menu, "Give", item_act[1]);
    try b.add(.menu, "Discard", item_act[2]);

    // Equipment slots.
    const equip = try decodePalTable(allocator, main_body, catalog.main_base, layout.data(0x8016A900), 5);
    try b.add(.menu, "Head", equip[0]);
    try b.add(.menu, "Body", equip[1]);
    try b.add(.menu, "Shield", equip[2]);
    try b.add(.menu, "Accessory 1", equip[3]);
    try b.add(.menu, "Accessory 2", equip[4]);
    try b.add(.menu, "None", try palMipsString(allocator, main_body, layout.shopCode(0x800CF468)));
    try b.add(.menu, "bits", try palMipsString(allocator, main_body, layout.shopCode(0x800D5A1C)));

    // Stat abbreviations (15-entry pointer table at NA 1.1 0x8017194C).
    const stats = try decodePalTable(allocator, main_body, catalog.main_base, layout.lateData(0x8017194C), 12);
    try b.add(.menu, "PWR", stats[0]);
    try b.add(.menu, "SKL", stats[1]);
    try b.add(.menu, "DEF", stats[2]);
    try b.add(.menu, "SPD", stats[3]);
    try b.add(.menu, "MGC", stats[4]);
    try b.add(.menu, "LUK", stats[5]);
    try b.add(.menu, "HP", stats[6]);
    try b.add(.menu, "ATK", stats[8]);
    try b.add(.menu, "ARM", stats[9]);
    try b.add(.menu, "LV", stats[10]);
    try b.add(.menu, "EXP", stats[11]);

    // Item overload prompt and actions.
    const overload = try decodePalTable(allocator, main_body, catalog.main_base, layout.data(0x8016B2F8), 12);
    try b.add(.menu, "Overloaded", try singleLine(allocator, overload[0]));
    try b.add(.menu, "Gave up on", try singleLine(allocator, overload[2]));
    try b.add(.menu, "Choose item to discard", try singleLine(allocator, overload[3]));
    try b.add(.menu, "You're already equipped.", try singleLine(allocator, overload[4]));
    try b.add(.menu, "Drop", try singleLine(allocator, overload[8]));
    try b.add(.menu, "Do not drop", try singleLine(allocator, overload[9]));
    try b.add(.menu, "Give up", try singleLine(allocator, overload[10]));
    try b.add(.menu, "Don't give up", try singleLine(allocator, overload[11]));

    // Battle outcome / bribe / escape notices.
    try b.add(.menu, "Obtained", try singleLine(allocator, try palMipsString(allocator, main_body, layout.battleCode(0x800E909C))));
    try b.add(.menu, "Escape blocked", try singleLine(allocator, try palMipsString(allocator, main_body, layout.battleCode(0x800EE31C))));
    try b.add(.menu, "Paid", try singleLine(allocator, try palMipsString(allocator, main_body, layout.battleCode(0x800EE4EC))));
    try b.add(.menu, "You failed to make a deal", try singleLine(allocator, try palMipsString(allocator, main_body, layout.battleCode(0x800EE4C0))));

    // Shop actions.
    const shop = try decodePalTable(allocator, main_body, catalog.main_base, layout.data(0x8016AE8C), 3);
    try b.add(.menu, "Buy", shop[0]);
    try b.add(.menu, "Sell", shop[1]);
    try b.add(.menu, "End", shop[2]);

    // Yes / No confirmations.
    const yes_no = try decodePalTable(allocator, main_body, catalog.main_base, layout.data(0x8016AEA0), 2);
    try b.add(.menu, "Yes", yes_no[0]);
    try b.add(.menu, "No", yes_no[1]);

    // Blacksmith actions.
    const smith = try decodePalTable(allocator, main_body, catalog.main_base, layout.data(0x8016AFE8), 3);
    try b.add(.menu, "Sharpen", smith[0]);
    try b.add(.menu, "Rune fragment", smith[1]);

    // Rune master actions.
    const rune_m = try decodePalTable(allocator, main_body, catalog.main_base, layout.data(0x8016B160), 3);
    try b.add(.menu, "Attach crystal", rune_m[0]);
    try b.add(.menu, "Remove rune", rune_m[1]);
    try b.add(.menu, "Remove", rune_m[1]);

    // Appraiser actions.
    const appr = try decodePalTable(allocator, main_body, catalog.main_base, layout.data(0x8016B21C), 3);
    try b.add(.menu, "Appraise", appr[0]);

    // Battle party menu and 5-command block (via MAIN.EXE MIPS address pairs).
    try b.add(.menu, "Fight", try palMipsString(allocator, main_body, layout.battleCode(0x800EF038)));
    try b.add(.menu, "Let go", try palMipsString(allocator, main_body, layout.battleCode(0x800EF058)));
    try b.add(.menu, "Run", try palMipsString(allocator, main_body, layout.battleCode(0x800EF09C)));
    try b.add(.menu, "Bribe", try palMipsString(allocator, main_body, layout.battleCode(0x800EF0C0)));
    try b.add(.menu, "Free Will", try palMipsString(allocator, main_body, layout.battleCode(0x800EF0E4)));
    const b_cmds = try splitLines(5, try palMipsString(allocator, main_body, layout.battleCode(0x800EF398)));
    try b.add(.menu, "Attack", b_cmds[0]);
    try b.add(.menu, "Defend", b_cmds[1]);
    try b.add(.menu, "Rune", b_cmds[2]);
    try b.add(.menu, "Item", b_cmds[3]);
    try b.add(.menu, "Unite", b_cmds[4]);

    // Storage (AZUKARI.BIN).
    const azu_off: u32 = if (id == .north_america_1_0) 0x5724 else 0x5778;
    const azu = try decodePalTable(allocator, azukari, overlay_base, overlay_base + azu_off, 4);
    try b.add(.menu, "Deposit", azu[0]);
    try b.add(.menu, "Withdraw", azu[1]);

    // Duel commands (PAN_TEO.BIN).
    const duel_cmds = try decodePalTable(allocator, duel, overlay_base, overlay_base + 0xA0DC, 3);
    try b.add(.duel, "Attack", duel_cmds[0]);
    try b.add(.duel, "Defend", duel_cmds[1]);
    try b.add(.duel, "Desperate Attack", duel_cmds[2]);

    // War commands and faction names (WAR_GARA.BIN).
    const war_cmds = try splitLines(4, try decodePalAt(allocator, war, overlay_base, overlay_base + 0x16DBC));
    try b.add(.war, "charge", war_cmds[0]);
    try b.add(.war, "bow", war_cmds[1]);
    try b.add(.war, "magic", war_cmds[2]);
    try b.add(.war, "special", war_cmds[3]);
    try b.add(.war, "Liberation Army", try decodePalAt(allocator, war, overlay_base, overlay_base + 0x1BC08));
    try b.add(.war, "Imperial Army", try decodePalAt(allocator, war, overlay_base, overlay_base + 0x1BC18));

    return b.finish();
}

pub fn compile(
    io: std.Io,
    allocator: std.mem.Allocator,
    image: *disc.Image,
    entries: []const catalog.CatalogEntry,
    exe: ps1.Executables,
    field_events_bytes: []const u8,
) !?Translation {
    const is_jp = exe.profile.id.isJapanese();
    const is_pal_localized = text.active_pal_translation != null;
    if (!is_jp and !is_pal_localized) return null;

    const azukari = try readDiscFile(io, allocator, image, entries, azukari_path);
    const duel = try readDiscFile(io, allocator, image, entries, duel_path);
    const war = try readDiscFile(io, allocator, image, entries, war_path);

    const labels = if (is_jp)
        try collectJapanese(allocator, exe.boot.body, exe.main.body, azukari, duel, war, exe.profile.id)
    else
        try collectPalLocalized(allocator, exe.boot.body, exe.main.body, azukari, duel, war, exe.profile.id);

    const field_sha = try allocator.dupe(u8, &catalog.sha256Hex(field_events_bytes));
    const main_sha = try allocator.dupe(u8, &exe.main.file_sha256);
    const boot_sha = try allocator.dupe(u8, &exe.boot.file_sha256);
    return .{
        .schema = "suikoden-translation/2",
        .field_sha256 = field_sha,
        .font = &.{},
        .source = .{
            .release = @tagName(exe.profile.id),
            .main_sha256 = main_sha,
            .boot_sha256 = boot_sha,
        },
        .labels = labels,
        .rooms = &.{},
    };
}

pub fn writeIfLocalized(
    io: std.Io,
    allocator: std.mem.Allocator,
    image: *disc.Image,
    entries: []const catalog.CatalogEntry,
    field_events_bytes: []const u8,
    field_events_path: []const u8,
) !bool {
    const battle_dir = std.fs.path.dirname(field_events_path) orelse return false;
    if (!std.mem.eql(u8, std.fs.path.basename(battle_dir), "battle")) return false;
    const pkg_root = std.fs.path.dirname(battle_dir) orelse return false;

    const exe = try ps1.executables(io, allocator, image, entries);
    defer exe.deinit(allocator);
    const pack = try compile(io, allocator, image, entries, exe, field_events_bytes) orelse return false;

    const field_dir = try std.fs.path.join(allocator, &.{ pkg_root, "field" });
    try std.Io.Dir.cwd().createDirPath(io, field_dir);
    const out_path = try std.fs.path.join(allocator, &.{ field_dir, "localization.zon" });
    const result = try cli_paths.writeFileIfChanged(io, out_path, try zon_fmt.stringifyCompactAlloc(allocator, pack));
    std.log.info("{t} {d} native UI labels -> {s}", .{ result, pack.labels.len, out_path });
    return true;
}

pub fn writeExplicit(ctx: disc.Context, field_events_path: []const u8, output_path: []const u8) !void {
    const allocator = ctx.allocator;
    const field_bytes = try std.Io.Dir.cwd().readFileAlloc(ctx.io, field_events_path, allocator, .limited(field_events.BattleRooms.max_bytes));
    var image = try disc.resolve(ctx, null);
    defer image.close(ctx.io);
    const entries = try catalog.readCatalog(ctx.io, allocator, &image);
    const exe = try ps1.executables(ctx.io, allocator, &image, entries);
    defer exe.deinit(allocator);
    const pack = try compile(ctx.io, allocator, &image, entries, exe, field_bytes) orelse return error.DiscHasNoLocalizedUiLabels;
    const result = try cli_paths.writeFileIfChanged(ctx.io, output_path, try zon_fmt.stringifyCompactAlloc(allocator, pack));
    std.log.info("{t} {d} native UI labels -> {s}", .{ result, pack.labels.len, output_path });
}

test "ui label helpers split pairs, split lines, and deduplicate sorted labels" {
    const allocator = std.testing.allocator;
    const pair = try splitSpacePair("道具 強さ ");
    try std.testing.expectEqualStrings("道具", pair[0]);
    try std.testing.expectEqualStrings("強さ", pair[1]);

    const lines = try splitLines(4, "Charge\nArc\nMagie\nAutres");
    try std.testing.expectEqualStrings("Charge", lines[0]);
    try std.testing.expectEqualStrings("Autres", lines[3]);

    var builder: Builder = .{ .allocator = allocator };
    defer {
        for (builder.items.items) |row| allocator.free(row.text);
        builder.items.deinit(allocator);
    }
    try builder.add(.war, "charge", " 突撃 ");
    try builder.add(.menu, "End", "終わり");
    try builder.add(.menu, "End", "ignored_duplicate");
    try builder.add(.menu, "Buy", "買う");
    const sorted = try builder.finish();
    defer {
        for (sorted) |row| allocator.free(row.text);
        allocator.free(sorted);
    }
    try std.testing.expectEqual(@as(usize, 3), sorted.len);
    try std.testing.expectEqual(Domain.menu, sorted[0].domain);
    try std.testing.expectEqualStrings("Buy", sorted[0].key);
    try std.testing.expectEqualStrings("買う", sorted[0].text);
    try std.testing.expectEqualStrings("End", sorted[1].key);
    try std.testing.expectEqualStrings("終わり", sorted[1].text);
    try std.testing.expectEqual(Domain.war, sorted[2].domain);
    try std.testing.expectEqualStrings("突撃", sorted[2].text);

    const collapsed = try singleLine(allocator, " Wähle ein\n Objekt  ");
    defer allocator.free(collapsed);
    try std.testing.expectEqualStrings("Wähle ein Objekt", collapsed);

    const stats6 = try splitCodepoints(6, "力技守速魔運");
    try std.testing.expectEqualStrings("力", stats6[0]);
    try std.testing.expectEqualStrings("運", stats6[5]);
}
