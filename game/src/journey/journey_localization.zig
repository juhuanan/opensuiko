//! Load a compiled Japanese field dialogue overlay into the campaign bindings.
const std = @import("std");
const events = @import("field_events");
const zon = @import("zon_load");
const ui = @import("ui_font");
pub const Locale = events.Localization;

fn hash(a: std.mem.Allocator, parts: []const []const u8) ![]const u8 {
    var h = std.crypto.hash.sha2.Sha256.init(.{});
    for (parts) |bytes| h.update(bytes);
    return a.dupe(u8, &std.fmt.bytesToHex(h.finalResult(), .lower));
}

pub fn load(a: std.mem.Allocator, backing: std.mem.Allocator, io: std.Io, dir: std.Io.Dir, source: []const u8, rooms: *events.BattleRooms, ui_font: *?ui.Font) !?Locale {
    const raw = dir.readFileAlloc(io, Locale.path, backing, .limited(32 * 1024 * 1024)) catch |err| switch (err) {
        error.FileNotFound => return null,
        else => return err,
    };
    defer backing.free(raw);
    const parsed = try zon.parseWireWithScratch(Locale, a, backing, raw, .{});
    const pack = parsed.value;
    if (!std.mem.eql(u8, pack.schema, "suikoden-field-localization/1") or pack.font.len == 0 or pack.font.len > 1024 or pack.rooms.len == 0 or pack.rooms.len > rooms.bindings.len) return error.InvalidFieldLocalization;
    if (!std.mem.eql(u8, pack.field_sha256, try hash(a, &.{source}))) return error.FieldLocalizationSourceMismatch;
    for (pack.timing) |row| if (row.normal_pace == 0 or row.normal_pace > 5 or row.pressed_pace > 2 or row.wait_multiplier > 17 or row.pace_multiplier > 36) return error.InvalidFieldLocalization;
    const font = if (ui_font.*) |*f| f else return error.MissingUiFont;
    const glyphs = try a.alloc(ui.Glyph, pack.font.len);
    for (pack.font, glyphs, 0..) |cell, *glyph, i| {
        const ch = cell.character;
        if (ch.len == 0 or (ch.len == 1 and ch[0] < 32) or (std.unicode.utf8ByteSequenceLength(ch[0]) catch return error.InvalidFieldLocalization) != ch.len or !std.unicode.utf8ValidateSlice(ch)) return error.InvalidFieldLocalization;
        for (cell.ink, cell.shadow) |ink, shadow| if ((ink | shadow) > 0xfff or ink & shadow != 0) return error.InvalidFieldLocalization;
        glyph.* = .{ .character = ch, .advance = 12, .field_font = true, .rect = .{ .x = @intCast(i % 32 * 12), .y = @intCast(i / 32 * 12), .w = 12, .h = 12 } };
    }
    std.mem.sort(ui.Glyph, glyphs, {}, struct {
        fn less(_: void, l: ui.Glyph, r: ui.Glyph) bool {
            return std.mem.lessThan(u8, l.character, r.character);
        }
    }.less);
    for (glyphs[1..], glyphs[0 .. glyphs.len - 1]) |next, prev| if (std.mem.eql(u8, next.character, prev.character)) return error.DuplicateFieldGlyph;
    font.field_glyphs = glyphs;

    const identity = try hash(a, &.{raw});
    const bindings = try a.dupe(events.Binding, rooms.bindings);
    for (pack.rooms) |localized| {
        const index = rooms.binding_indices.get(localized.id) orelse return error.UnknownFieldLocalizationRoom;
        const binding = &bindings[index];
        if (binding.localized_timing != null or localized.texts.len == 0 or localized.texts.len > binding.dialogue.texts.len) return error.InvalidFieldLocalization;
        const texts = try a.dupe(@typeInfo(@TypeOf(binding.dialogue.texts)).pointer.child, binding.dialogue.texts);
        const translated_indices = try a.alloc(bool, texts.len);
        @memset(translated_indices, false);
        for (localized.texts, 0..) |translated, n| {
            if (translated.origins.len == 0 or translated.tokens.len > 4096) return error.InvalidFieldLocalization;
            for (localized.texts[0..n]) |prior| if (std.mem.eql(u8, prior.id, translated.id)) return error.InvalidFieldLocalization;
            for (texts, 0..) |*current, i| {
                if (!std.mem.eql(u8, current.id, translated.id)) continue;
                current.tokens = translated.tokens;
                translated_indices[i] = true;
                break;
            } else return error.UnknownFieldLocalizationText;
        }
        binding.dialogue.texts = texts;
        binding.localized_texts = translated_indices;
        binding.localized_timing = pack.timing;
        for (&binding.dialogue.configuration, pack.timing) |*config, timing| {
            config.* = .{ .normal_pace = timing.normal_pace, .pressed_pace = timing.pressed_pace };
        }
        binding.dialogue.allow_pages = true;
        binding.dialogue.allow_substitution = true;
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
    return pack;
}
