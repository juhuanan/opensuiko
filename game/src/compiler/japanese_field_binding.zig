//! Bind a localized line only when the actor's two source programs agree on
//! control flow and the original English line agrees with Journey's command.
const std = @import("std");
const events = @import("field_events");
const disc = @import("disc.zig");
const catalog = @import("catalog.zig");
const ps1 = @import("ps1_release.zig");
const region = @import("region.zig");
const messages = @import("field_message.zig");
const script_pairs = @import("field_message_pairs.zig");
const english = @import("field_tokens.zig");
const jp = @import("japanese_text.zig");
const dialogue = @import("japanese_dialogue.zig");
const Locale = events.Localization;
const Text = Locale.Entry;
const Index = @import("japanese_field_index.zig").Index;
const Op = @import("japanese_field_index.zig").Op;
const Reading = struct { op: Op = .line, count: u8 = 0, tokens: []const jp.DialogueToken, origins: []const Locale.Origin };
const Name = struct { bytes: []const u8, offset: usize };
fn bootUpload(boot: catalog.ExeImage, instruction: u32) !usize {
    const at = try catalog.toOffset(catalog.slus_base, instruction, boot.body.len);
    const va = try @import("war_source.zig").address(boot.body, at);
    return catalog.psx_header_size + try catalog.toOffset(catalog.slus_base, va, boot.body.len);
}

const Token = @typeInfo(@FieldType(Text, "tokens")).pointer.child;
const Room = events.BattleRooms.Room;
const Allocator = std.mem.Allocator;
const unresolved_cell = "\u{e0ec}";

fn glyphs(a: Allocator, file: []const u8, font_file_offset: usize) ![]const Locale.Glyph {
    var out: std.ArrayList(Locale.Glyph) = .empty;
    for (jp.glyphs, 0..) |value, id| {
        const ch = value orelse if (id == 0xec) unresolved_cell else continue;
        var glyph = Locale.Glyph{ .character = ch, .ink = @splat(0), .shadow = @splat(0) };
        if (id == 0x10) {
            try out.append(a, glyph);
            continue;
        }
        const page = font_file_offset + (id / 100) * 8192;
        if (file.len < page + 8192) return error.TruncatedJapaneseFont;
        for (0..12) |y| for (0..12) |x| {
            const u = id % 10 * 12 + x;
            const v = id / 10 % 10 * 12 + y;
            const index = file[page + v * 64 + u / 2] >> @intCast(4 * (u % 2)) & 15;
            const bit = @as(u16, 1) << @intCast(x);
            switch (index) {
                0 => {},
                1 => glyph.ink[y] |= bit,
                2 => glyph.shadow[y] |= bit,
                else => return error.UnexpectedJapaneseFontColor,
            }
        };
        try out.append(a, glyph);
    }
    return out.toOwnedSlice(a);
}

pub fn sourceFont(a: Allocator, boot: catalog.ExeImage) ![]const Locale.Glyph {
    return glyphs(a, boot.file, try bootUpload(boot, 0x8001140c));
}

pub fn localized(a: Allocator, source: []const jp.DialogueToken) ![]const Token {
    var out: std.ArrayList(Token) = .empty;
    for (source) |unit| switch (unit) {
        .text => |bytes| {
            var it = (try std.unicode.Utf8View.init(try a.dupe(u8, bytes))).iterator();
            while (it.nextCodepointSlice()) |ch| try out.append(a, .{ .kind = .glyph, .text = ch });
        },
        .font_cell => |cell| if (cell == 0xec) try out.append(a, .{ .kind = .glyph, .text = unresolved_cell }) else return error.UnknownFontCell,
        .timing => |value| try out.append(a, .{ .kind = .timing, .value = value }),
        inline else => |_, tag| try out.append(a, .{ .kind = @field(@FieldType(Token, "kind"), @tagName(tag)) }),
    };
    return out.toOwnedSlice(a);
}

fn sameLine(first: []const jp.DialogueToken, second: []const jp.DialogueToken) bool {
    if (first.len != second.len) return false;
    for (first, second) |l, r| {
        if (@as(std.meta.Tag(jp.DialogueToken), l) != @as(std.meta.Tag(jp.DialogueToken), r)) return false;
        if (l == .text) {
            if (!std.mem.eql(u8, l.text, r.text)) return false;
        } else if (!std.meta.eql(l, r)) return false;
    }
    return true;
}

const Match = struct { source: ?Reading = null, conflict: bool = false };

const Translated = struct { entry: dialogue.Entry, origin: Locale.Origin };

fn translation(packet: dialogue.Packet, overlay: dialogue.Overlay, room: u8, row: region.EventRow) ?Translated {
    const ref = messages.Reference.fromRow(row) catch return null;
    const entry = packet.lookup(overlay, room, ref) orelse return null;
    return .{ .entry = entry, .origin = .{ .file = if (ref == .common) .main else .overlay, .offset = entry.offset } };
}

// Recover the queued records consumed by opcode 05. A menu can occupy one
// multi-line record or one record per option. Apply the campaign's option
// count on both sides (the inn's save arm is owned by the pause menu).
fn choice(a: Allocator, en: []const u8, ja: []const u8, main: []const u8, er: region.RoomRecord, number: u8, packet: dialogue.Packet, overlay: dialogue.Overlay, initial: script_pairs.Line, count: usize, expected: anytype) !?Reading {
    var lines: [5][]const @import("field_ast.zig").Token = undefined;
    var translations: [5][]const jp.DialogueToken = undefined;
    var origins: [5]Locale.Origin = undefined;
    var n: usize = 0;
    var pair = initial;
    var edges: std.ArrayList(usize) = .empty;
    for (0..32) |_| {
        if (pair.english.op != pair.japanese.op) return null;
        switch (pair.english.op) {
            4, 0x1c => {
                if (n == lines.len or pair.english.operands[0] != initial.english.operands[0] or pair.japanese.operands[0] != initial.japanese.operands[0]) return null;
                const ref = messages.Reference.fromRow(pair.english) catch return null;
                const raw = ref.englishRecord(en, er, main, .reference) catch return null;
                lines[n] = english.decodeTextTokens(a, raw.bytes, raw.start) catch |err| switch (err) {
                    error.OutOfMemory => return err,
                    else => return null,
                };
                const translated = translation(packet, overlay, number, pair.japanese) orelse return null;
                translations[n] = translated.entry.tokens;
                origins[n] = translated.origin;
                n += 1;
            },
            0x0b, 0x12, 0x17 => if (!std.mem.eql(u8, pair.english.operands, pair.japanese.operands)) return null,
            5 => {
                if (!dialogue.sameChoice(pair.english.operands, pair.japanese.operands)) return null;
                const total = pair.english.operands[1];
                const policy: english.MenuPolicy = if (total != count and
                    try messages.menuEndsInSave(a, en, pair.english) and try messages.menuEndsInSave(a, ja, pair.japanese)) .inn else .ordinary;
                if (policy.displayedCount(total) != count) return null;
                const merged = english.mergeGraphMenu(a, lines[0..n], count, total > count) catch |err| switch (err) {
                    error.OutOfMemory => return err,
                    else => return null,
                };
                if (!english.equalTokens(merged, expected)) return null;
                const choices = try choiceRows(a, translations[0..n]);
                if (choices.len != total) return null;
                return .{ .op = .choice, .count = @intCast(count), .tokens = try joinRows(a, choices[0..count]), .origins = try a.dupe(Locale.Origin, origins[0..n]) };
            },
            else => return null,
        }
        const left = pair.english.pc + 1 + pair.english.operands.len;
        const right = pair.japanese.pc + 1 + pair.japanese.operands.len;
        pair = .{
            .english = region.traceFieldRow(a, en, left, &edges) catch |err| switch (err) {
                error.OutOfMemory => return err,
                else => return null,
            },
            .japanese = region.traceFieldRow(a, ja, right, &edges) catch |err| switch (err) {
                error.OutOfMemory => return err,
                else => return null,
            },
        };
    }
    return null;
}

pub fn choiceRows(a: Allocator, translations: []const []const jp.DialogueToken) ![][]const jp.DialogueToken {
    var rows: std.ArrayList([]const jp.DialogueToken) = .empty;
    for (translations) |line| {
        var current: std.ArrayList(jp.DialogueToken) = .empty;
        for (line) |token| {
            if (token == .page) continue;
            if (token == .newline) {
                if (translations.len == 1 and current.items.len != 0) {
                    try rows.append(a, try current.toOwnedSlice(a));
                }
            } else try current.append(a, token);
        }
        if (current.items.len > 0) try rows.append(a, current.items);
    }
    return rows.toOwnedSlice(a);
}

pub fn joinRows(a: Allocator, rows: []const []const jp.DialogueToken) ![]const jp.DialogueToken {
    var out: std.ArrayList(jp.DialogueToken) = .empty;
    for (rows, 0..) |row, i| {
        if (i != 0) try out.append(a, .newline);
        try out.appendSlice(a, row);
    }
    return out.toOwnedSlice(a);
}

const CampaignToken = @import("field_ast.zig").Token;
const RewardText = struct { expected: []const CampaignToken, reading: Reading };

/// Item and money chests construct their text in MAIN, outside the area's
/// message tables. Verify the source reward and guard on both discs first.
fn chestTexts(a: Allocator, en: []const u8, ja: []const u8, actor: region.Entity, other: region.Entity, main: []const u8, exe: ps1.Executables, packet: dialogue.Packet) ![]const RewardText {
    const field_compiler = @import("field.zig");
    const common = packet.common.entries;
    if (common.len < 5) return error.MissingCommonDialogue;
    var result: std.ArrayList(RewardText) = .empty;
    if (field_compiler.discoveredChest(en, actor)) |reward| {
        const japanese = field_compiler.discoveredChest(ja, other) orelse return &.{};
        if (!std.meta.eql(reward, japanese)) return &.{};
        const item = try @import("items.zig").namedItemForRelease(a, exe, japanese.item);
        const offset = try catalog.toOffset(catalog.main_base, item.record_address, exe.main.body.len);
        // MAIN 0x801417C4 checks the class and either emits the antique
        // message or prepends up to eight name cells to the acquisition suffix.
        const antique = try catalog.readU16(exe.main.body, offset + 0x14) & 0x7000 != 0;
        const suffix = common[if (antique) @as(usize, 3) else 2];
        var units: std.ArrayList(jp.DialogueToken) = .empty;
        if (!antique) try units.append(a, .{ .text = item.name });
        try units.appendSlice(a, suffix.tokens);
        try result.append(a, .{
            .expected = try field_compiler.acquisitionTokens(a, main, reward.item),
            .reading = .{ .op = .item, .tokens = units.items, .origins = try a.dupe(Locale.Origin, &.{ .{ .file = .main, .offset = offset }, .{ .file = .main, .offset = suffix.offset } }) },
        });
        // Journey reports the failure and returns to the field. Use only the
        // source notice before the original discard question.
        if (common[0].tokens.len != 3 or common[0].tokens[0] != .text or common[0].tokens[1] != .newline) return error.InvalidCommonDialogue;
        try result.append(a, .{
            .expected = try english.speakerTokens(a, "Carrying too many items."),
            .reading = .{ .op = .carrying, .tokens = common[0].tokens[0..1], .origins = try a.dupe(Locale.Origin, &.{.{ .file = .main, .offset = common[0].offset }}) },
        });
    } else if (field_compiler.discoveredMoneyChest(en, actor)) |reward| {
        const japanese = field_compiler.discoveredMoneyChest(ja, other) orelse return &.{};
        if (!std.meta.eql(reward, japanese)) return &.{};
        var units: std.ArrayList(jp.DialogueToken) = .empty;
        try units.append(a, .{ .text = try std.fmt.allocPrint(a, "{d}", .{reward.amount}) });
        try units.appendSlice(a, common[4].tokens);
        try result.append(a, .{
            .expected = try reward.englishTokens(a),
            .reading = .{ .op = .money, .tokens = units.items, .origins = try a.dupe(Locale.Origin, &.{ .{ .file = .overlay, .offset = other.stream_offsets[2].? }, .{ .file = .main, .offset = common[4].offset } }) },
        });
    }
    return result.items;
}

fn remember(m: *Match, reading: Reading) void {
    if (m.source) |prior| {
        if (prior.tokens.ptr != reading.tokens.ptr and !sameLine(prior.tokens, reading.tokens)) m.conflict = true;
    } else m.source = reading;
}

fn matchRoom(a: Allocator, scratch: Allocator, room: Room, en: []const u8, ja: []const u8, main: []const u8, exe: ps1.Executables, packet: dialogue.Packet, overlay: dialogue.Overlay, locations: *std.ArrayList(Index.Entry)) ![]const Text {
    const bodies = room.dialogue.?.texts;
    const number = room.population.source.room;
    const er = (try region.roomRecord(en, number)) orelse return &.{};
    const jr = (try region.roomRecord(ja, number)) orelse return &.{};
    const ee = try region.roomEntities(scratch, en, er);
    const je = try region.roomEntities(scratch, ja, jr);
    const matches = try scratch.alloc(Match, bodies.len);
    @memset(matches, .{});
    for (room.content.programs) |program| {
        const confirmed = try scratch.alloc(bool, program.commands.len);
        @memset(confirmed, false);
        source: {
            if (program.entity >= ee.len) break :source;
            const actor = ee[program.entity];
            const other = region.counterpart(program.entity, ee, je) orelse break :source;
            const rewards = try chestTexts(scratch, en, ja, actor, other, main, exe, packet);
            for (rewards) |reward| for (program.commands, 0..) |cmd, ci| {
                if (cmd.kind != .text) continue;
                const text = room.content.text(cmd.text.?) orelse continue;
                if (!english.equalTokens(text.tokens, reward.expected)) continue;
                for (bodies, matches) |body, *m| if (std.mem.eql(u8, body.id, text.id)) {
                    remember(m, reward.reading);
                    confirmed[ci] = true;
                    break;
                };
            };
            const positions = script_pairs.Positions{ .en = actor.stream_offsets[2] orelse break :source, .ja = other.stream_offsets[2] orelse break :source };
            const pairs = try script_pairs.match(scratch, en, ja, positions);
            for (pairs) |pair| {
                const tr = translation(packet, overlay, number, pair.japanese) orelse continue;
                const ref = messages.Reference.fromRow(pair.english) catch continue;
                const raw = ref.englishRecord(en, er, main, .reference) catch continue;
                const original = english.decodeTextTokens(scratch, raw.bytes, raw.start) catch |err| switch (err) {
                    error.OutOfMemory => return err,
                    else => continue,
                };
                for (program.commands, 0..) |cmd, ci| {
                    // Journey lowers both source windows into its existing field box.
                    if (cmd.kind != .text) continue;
                    const id = cmd.text orelse continue;
                    const expected = room.content.text(id) orelse continue;
                    const chosen: Reading = if (ci + 1 < program.commands.len and program.commands[ci + 1].kind == .choice)
                        (try choice(scratch, en, ja, main, er, number, packet, overlay, pair, program.commands[ci + 1].options.?, expected.tokens)) orelse continue
                    else if (english.equalTokens(expected.tokens, original)) .{ .tokens = tr.entry.tokens, .origins = try scratch.dupe(Locale.Origin, &.{tr.origin}) } else continue;
                    for (bodies, matches) |body, *m| if (std.mem.eql(u8, body.id, id)) {
                        confirmed[ci] = true;
                        remember(m, chosen);
                        break;
                    };
                }
            }
        }
        // English lines are interned by content. Only replace a shared ID
        // when every command using it has a compatible source witness.
        for (program.commands, confirmed) |cmd, ok| {
            if (cmd.kind != .text or ok) continue;
            for (bodies, matches) |body, *m| if (std.mem.eql(u8, body.id, cmd.text.?)) {
                m.conflict = true;
                break;
            };
        }
    }
    var out: std.ArrayList(Text) = .empty;
    for (matches, bodies, 0..) |m, body, index| if (!m.conflict) {
        const src = m.source orelse continue;
        try locations.append(a, try Index.entry(a, index, src.op, src.count, src.origins));
        try out.append(a, .{ .id = body.id, .tokens = try localized(a, src.tokens), .origins = try a.dupe(Locale.Origin, src.origins) });
    };
    return out.toOwnedSlice(a);
}

// MAIN 0x80145C68 looks up party IDs through the order table, then
// reads compact names below ID 120 and halfword names for the remaining IDs.
pub fn speakerNames(a: Allocator, body: []const u8) ![256]?Name {
    return speakerNamesForRelease(a, body, .japan_1_1);
}

pub fn speakerNamesForRelease(a: Allocator, body: []const u8, release: ps1.Id) ![256]?Name {
    const mips = @import("war_source.zig");
    const ids_ref: u32 = if (release == .japan_original) 0x801447a4 else 0x80145c88;
    const tbl_ref: u32 = if (release == .japan_original) 0x801447ec else 0x80145cd0;
    const ids = try catalog.toOffset(catalog.main_base, try mips.address(body, try catalog.toOffset(catalog.main_base, ids_ref, body.len)), body.len);
    const table = try catalog.toOffset(catalog.main_base, try mips.address(body, try catalog.toOffset(catalog.main_base, tbl_ref, body.len)), body.len);
    var names: [256]?Name = @splat(null);
    for (1..256) |i| {
        const id: u8 = @intCast(i);
        if (english.speakerName(id) == null) continue;
        const idx = if (id < 110) (std.mem.indexOfScalar(u8, body[ids..][0..109], id) orelse continue) + 1 else i;
        const offset = try catalog.toOffset(catalog.main_base, try catalog.readU32(body, table + idx * 4), body.len);
        names[i] = .{ .bytes = try jp.decode(a, body[offset..], if (id < 120) .compact else .little_endian_u16), .offset = offset };
    }
    return names;
}

fn addSpeakers(a: Allocator, out: *std.ArrayList(Text), room: Room, names: *const [256]?Name, locations: *std.ArrayList(Index.Entry)) !void {
    const d = room.dialogue.?;
    for (d.texts, 0..) |txt, index| {
        var name: ?Name = null;
        var seen = false;
        for (d.prefixes) |p| {
            if ((p.text orelse continue) != index) continue;
            seen = true;
            const program = room.content.program(p.program) orelse return error.MissingFieldSpeaker;
            if (p.command >= program.commands.len) return error.MissingFieldSpeaker;
            const command = program.commands[p.command];
            const character = switch (command.kind) {
                .start_or_wait_dialogue => command.code orelse return error.MissingFieldSpeaker,
                .speaker => command.image orelse return error.MissingFieldSpeaker,
                else => return error.MissingFieldSpeaker,
            };
            const value = names[character] orelse {
                name = null;
                break;
            };
            if (name) |old| if (!std.mem.eql(u8, old.bytes, value.bytes)) {
                name = null;
                break;
            };
            name = value;
        }
        if (!seen or name == null) continue;
        var units: [2]jp.DialogueToken = .{ .{ .text = name.?.bytes }, .newline };
        const trailing = txt.tokens.len > 0 and txt.tokens[txt.tokens.len - 1].kind == .newline;
        try locations.append(a, try Index.entry(a, index, .speaker, @intFromBool(trailing), &.{.{ .file = .main, .offset = name.?.offset }}));
        try out.append(a, .{ .id = txt.id, .tokens = try localized(a, units[0..if (trailing) @as(usize, 2) else 1]), .origins = try a.dupe(Locale.Origin, &.{.{ .file = .main, .offset = name.?.offset }}) });
    }
}

pub fn compile(ctx: disc.Context, na_path: []const u8, source: events.BattleRooms.Packet, source_bytes: []const u8, index_out: ?[]const u8) !Locale {
    try source.validateSchemas();
    const a = ctx.allocator;
    var japan = try disc.resolve(ctx, null);
    defer japan.close(ctx.io);
    var na = try disc.resolve(ctx, na_path);
    defer na.close(ctx.io);
    const jc = try catalog.readCatalog(ctx.io, a, &japan);
    const ec = try catalog.readCatalog(ctx.io, a, &na);
    const exe = try ps1.executables(ctx.io, a, &japan, jc);
    defer exe.deinit(a);
    const enexe = try ps1.executables(ctx.io, a, &na, ec);
    defer enexe.deinit(a);
    if (exe.profile.id != .japan_1_1 or enexe.profile.id != .north_america_1_1) return error.UnsupportedDialogueRelease;
    const packet = try dialogue.compile(ctx.io, a, &japan, jc);
    var rooms: std.ArrayList(Locale.Room) = .empty;
    var indexed: std.ArrayList(Index.Room) = .empty;
    const names = try speakerNames(a, exe.main.body);
    var count: usize = 0;
    for (packet.overlays) |overlay| {
        const e = catalog.findEntry(ec, overlay.path) catch continue;
        var area = std.heap.ArenaAllocator.init(std.heap.page_allocator);
        defer area.deinit();
        const en = try na.extract(ctx.io, area.allocator(), e.lba, e.size);
        const ja = try japan.extract(ctx.io, area.allocator(), overlay.lba, overlay.size);
        const digest = catalog.sha256Hex(en);
        for (source.rooms, 0..) |room, room_index| {
            const area_source = room.population.source;
            if (!std.mem.eql(u8, area_source.file, overlay.path) or room.dialogue == null or room.dialogue.?.texts.len == 0) continue;
            if (!std.mem.eql(u8, area_source.sha256, &digest)) return error.FieldSourceMismatch;
            var scratch = std.heap.ArenaAllocator.init(std.heap.page_allocator);
            defer scratch.deinit();
            var locations: std.ArrayList(Index.Entry) = .empty;
            const texts = try matchRoom(a, scratch.allocator(), room, en, ja, enexe.main.body, exe, packet, overlay, &locations);
            var rows: std.ArrayList(Text) = .empty;
            try rows.appendSlice(a, texts);
            try addSpeakers(a, &rows, room, &names, &locations);
            if (rows.items.len == 0) continue;
            count += rows.items.len;
            try indexed.append(a, .{ .room = @intCast(room_index), .overlay_sha256 = overlay.sha256, .texts = locations.items });
            try rooms.append(a, .{ .id = room.room, .file = overlay.path, .lba = overlay.lba, .sha256 = overlay.sha256, .texts = try rows.toOwnedSlice(a) });
        }
    }
    if (count == 0) return error.NoMatchingFieldDialogue;
    var total: usize = 0;
    for (source.rooms) |room| {
        if (room.dialogue) |data| total += data.texts.len;
    }
    std.log.info("{d}/{d} field texts localized in {d} campaign rooms", .{ count, total, rooms.items.len });
    if (index_out) |path| {
        const index = Index{ .schema = "suikoden-japanese-field-bindings/1", .field_sha256 = try a.dupe(u8, &catalog.sha256Hex(source_bytes)), .rooms = indexed.items };
        _ = try @import("cli_paths.zig").writeFileIfChanged(ctx.io, path, try @import("zon_fmt.zig").stringifyDenseAlloc(a, index));
    }
    return assemble(a, exe, source_bytes, rooms.items);
}

pub fn assemble(a: Allocator, exe: ps1.Executables, source_bytes: []const u8, rooms: []const Locale.Room) !Locale {
    const font_file_offset = try bootUpload(exe.boot, 0x8001140c);
    const palette = try bootUpload(exe.boot, 0x80011528);
    for (0..8) |row| {
        const colors = palette + row * 32;
        for ([_]u16{ 0, 0x7fff, 0x8000 }, 0..) |value, index| {
            if (try catalog.readU16(exe.boot.file, colors + 2 * index) != value) return error.UnexpectedJapaneseFontPalette;
        }
    }
    var result = Locale{ .schema = "suikoden-field-localization/1", .field_sha256 = try a.dupe(u8, &catalog.sha256Hex(source_bytes)), .main_sha256 = exe.profile.main_sha256, .main_lba = exe.main.lba, .boot_lba = exe.boot.lba, .font_file_offset = font_file_offset, .boot_sha256 = exe.profile.boot_sha256, .timing = undefined, .labels = try @import("item_translation.zig").labels(a, exe, null), .rooms = rooms, .font = try glyphs(a, exe.boot.file, font_file_offset) };
    const pace_va: u32 = if (exe.profile.id == .japan_original) 0x801765DC else 0x80173124;
    const at = try catalog.toOffset(catalog.main_base, pace_va, exe.main.body.len);
    for (&result.timing, 0..) |*timing, i| timing.* = .{
        .pressed_pace = exe.main.body[at + 4 * i],
        .normal_pace = exe.main.body[at + 4 * i + 1],
        .wait_multiplier = exe.main.body[at + 4 * i + 2],
        .pace_multiplier = exe.main.body[at + 4 * i + 3],
    };
    return result;
}
