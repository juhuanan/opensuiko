//! Bind authored translations or a disc-derived language pack to its exact field program.
const std = @import("std");
const events = @import("field_events");
const zon = @import("zon_load");
const ui = @import("ui_font");
const dialogue = @import("field_dialogue");
const DiscPack = events.Localization;
pub const Locale = dialogue.LanguageAtlas;

const Authored = dialogue.Translation;

fn hash(a: std.mem.Allocator, parts: []const []const u8) ![]const u8 {
    var h = std.crypto.hash.sha2.Sha256.init(.{});
    for (parts) |bytes| h.update(bytes);
    return a.dupe(u8, &std.fmt.bytesToHex(h.finalResult(), .lower));
}

pub fn load(a: std.mem.Allocator, backing: std.mem.Allocator, io: std.Io, dir: std.Io.Dir, source: []const u8, rooms: *events.BattleRooms, ui_font: *?ui.Font, path: *[]const u8) !?Locale {
    inline for (.{ Authored, DiscPack }) |Pack| {
        path.* = Pack.path;
        if (dir.readFileAlloc(io, Pack.path, backing, .limited(32 * 1024 * 1024))) |raw| {
            defer backing.free(raw);
            const pack = try zon.parseWireLeaky(Pack, backing, a, raw, .{});
            return try bind(a, raw, source, rooms, ui_font, pack);
        } else |err| if (err != error.FileNotFound) return err;
    }
    return null;
}

fn bind(a: std.mem.Allocator, raw: []const u8, source: []const u8, rooms: *events.BattleRooms, ui_font: *?ui.Font, pack: anytype) !Locale {
    const authored = @TypeOf(pack) == Authored;
    const schema = if (authored) "suikoden-field-translation/1" else "suikoden-field-localization/1";
    const labels = pack.labels;
    const game_pack = authored and std.mem.eql(u8, pack.schema, "suikoden-translation/2");
    if (authored and !game_pack and labels.len != 0) return error.InvalidFieldLocalization;
    if ((!game_pack and !std.mem.eql(u8, pack.schema, schema)) or (!authored and pack.font.len == 0) or pack.font.len > 1024 or (pack.rooms.len == 0 and !(game_pack and labels.len > 0)) or pack.rooms.len > rooms.bindings.len) return error.InvalidFieldLocalization;
    if (!std.mem.eql(u8, pack.field_sha256, try hash(a, &.{source}))) return error.FieldLocalizationSourceMismatch;
    if (!authored) {
        for (pack.timing) |row| if (row.normal_pace == 0 or row.normal_pace > 5 or row.pressed_pace > 2 or row.wait_multiplier > 17 or row.pace_multiplier > 36) return error.InvalidFieldLocalization;
    }
    var font = ui_font.* orelse return error.MissingUiFont;
    const glyphs = try a.alloc(ui.Glyph, pack.font.len);
    for (pack.font, glyphs, 0..) |cell, *glyph, i| {
        const ch = cell.character;
        if (!ui.printableCharacter(ch)) return error.InvalidFieldLocalization;
        for (cell.ink, cell.shadow) |ink, shadow| if ((ink | shadow) > 0xfff or ink & shadow != 0) return error.InvalidFieldLocalization;
        glyph.* = .{ .character = ch, .advance = 12, .field_font = true, .rect = .{ .x = @intCast(i % 32 * 12), .y = @intCast(i / 32 * 12), .w = 12, .h = 12 } };
    }
    std.mem.sort(ui.Glyph, glyphs, {}, struct {
        fn less(_: void, l: ui.Glyph, r: ui.Glyph) bool {
            return std.mem.lessThan(u8, l.character, r.character);
        }
    }.less);
    if (glyphs.len > 1) {
        for (glyphs[1..], glyphs[0 .. glyphs.len - 1]) |next, prev| if (std.mem.eql(u8, next.character, prev.character)) return error.DuplicateFieldGlyph;
    }
    font.field_glyphs = glyphs;
    if (labels.len > 0) {
        if (labels.len > 16384) return error.InvalidTranslationLabel;
        const sorted = try a.dupe(ui.Label, labels);
        std.mem.sort(ui.Label, sorted, {}, ui.Label.order);
        for (sorted, 0..) |row, i| {
            if (row.key.len == 0 or row.key.len > 4096 or !std.unicode.utf8ValidateSlice(row.key) or row.text.len == 0 or row.text.len > 4096) return error.InvalidTranslationLabel;
            if (i > 0 and !ui.Label.order({}, sorted[i - 1], row)) return error.DuplicateTranslationLabel;
            var chars = (try std.unicode.Utf8View.init(row.text)).iterator();
            while (chars.nextCodepointSlice()) |ch| {
                if (ch.len == 1 and ch[0] == '\n' and (row.domain == .war or row.domain == .duel)) continue;
                if (!ui.printableCharacter(ch) or font.localizedGlyph(ch) == null) return error.MissingFieldTranslationGlyph;
            }
        }
        font.labels = sorted;
    }

    const identity = try hash(a, &.{raw});
    const bindings = try a.dupe(events.Binding, rooms.bindings);
    for (pack.rooms) |localized| {
        const index = rooms.binding_indices.get(localized.id) orelse return error.UnknownFieldLocalizationRoom;
        const binding = &bindings[index];
        if (binding.localized_texts.len != 0 or localized.texts.len == 0 or localized.texts.len > binding.dialogue.texts.len) return error.InvalidFieldLocalization;
        const texts = try a.dupe(@typeInfo(@TypeOf(binding.dialogue.texts)).pointer.child, binding.dialogue.texts);
        const translated_indices = try a.alloc(bool, texts.len);
        @memset(translated_indices, false);
        for (localized.texts) |translated| {
            for (texts, 0..) |*current, i| {
                if (!std.mem.eql(u8, current.id, translated.id)) continue;
                if (translated_indices[i]) return error.InvalidFieldLocalization;
                if (authored) {
                    current.tokens = try translateRuns(a, current.tokens, translated.runs, font);
                } else {
                    if (translated.origins.len == 0 or translated.tokens.len > 4096) return error.InvalidFieldLocalization;
                    current.tokens = translated.tokens;
                }
                translated_indices[i] = true;
                break;
            } else return error.UnknownFieldLocalizationText;
        }
        binding.dialogue.texts = texts;
        binding.localized_texts = translated_indices;
        if (!authored) {
            binding.localized_timing = pack.timing;
            for (&binding.dialogue.configuration, pack.timing) |*config, timing| {
                config.* = .{ .normal_pace = timing.normal_pace, .pressed_pace = timing.pressed_pace };
            }
            binding.dialogue.allow_pages = true;
            binding.dialogue.allow_substitution = true;
        }
        try binding.dialogue.validate(binding.content);
        for (binding.dialogue.prefixes) |prefix| {
            const index_text = prefix.text orelse continue;
            if (!translated_indices[index_text]) continue;
            const tokens = texts[index_text].tokens;
            for (tokens, 0..) |unit, i| {
                if (unit.kind != .glyph and !(unit.kind == .newline and i + 1 == tokens.len)) return error.InvalidFieldLocalization;
            }
        }
        // Saved cursors and visible bytes are tied to this language edition.
        binding.dialogue.content_sha256 = try hash(a, &.{ binding.dialogue.content_sha256, identity });
        binding.context.dialogue_sha256 = binding.dialogue.content_sha256;
        binding.context.content_sha256 = try hash(a, &.{ binding.context.content_sha256, identity });
    }
    rooms.bindings = bindings;
    ui_font.* = font;
    return .{ .font = pack.font, .authored = authored };
}

// One UTF-8 string replaces each consecutive run of glyphs. Control tokens,
// including menu row breaks, substitutions and page waits, belong to the base.
fn translateRuns(a: std.mem.Allocator, source: []const dialogue.Token, runs: []const []const u8, font: ui.Font) ![]const dialogue.Token {
    var out: std.ArrayList(dialogue.Token) = .empty;
    var index: usize = 0;
    var in_run = false;
    var page_bytes: usize = 0;
    for (source) |token| {
        if (token.kind == .glyph) {
            if (in_run) continue;
            if (index >= runs.len or runs[index].len == 0) return error.InvalidFieldTranslationRuns;
            const run = runs[index];
            page_bytes += run.len;
            if (page_bytes > @sizeOf(@FieldType(dialogue.TextState, "buffer"))) return error.FieldTranslationTooLong;
            var chars = (try std.unicode.Utf8View.init(run)).iterator();
            while (chars.nextCodepointSlice()) |ch| {
                const cp = try std.unicode.utf8Decode(ch);
                if (cp < 32 or (cp >= 127 and cp <= 159)) return error.InvalidFieldTranslationRuns;
                if (font.localizedGlyph(ch) == null) return error.MissingFieldTranslationGlyph;
                try out.append(a, .{ .kind = .glyph, .text = ch });
            }
            index += 1;
            in_run = true;
        } else {
            in_run = false;
            if (token.kind == .page) page_bytes = 0;
            page_bytes += switch (token.kind) {
                .newline => @as(usize, 1),
                .player_name => @import("field").game_state.Member.max_name_bytes,
                .castle_name => @sizeOf(@FieldType(@import("field").game_state.Story, "castle_name")),
                .recruits_needed, .levels_needed => 2,
                else => 0,
            };
            try out.append(a, token);
        }
        if (out.items.len > 4096 or page_bytes > @sizeOf(@FieldType(dialogue.TextState, "buffer"))) return error.FieldTranslationTooLong;
    }
    if (index == 0 or index != runs.len) return error.InvalidFieldTranslationRuns;
    return out.items;
}
