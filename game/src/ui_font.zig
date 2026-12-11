//! Source-derived UI font and 9-slice dialogue window metadata.
const std = @import("std");
const zon_load = @import("zon_load");
const field = @import("field");

pub const Glyph = struct { character: []const u8, rect: ?field.Rect, advance: i16, field_font: bool = false };
pub const WindowRole = enum { center, top_left, top_right, bottom_left, bottom_right, top, bottom, left, right };
pub const WindowPiece = struct { role: WindowRole, rect: field.Rect };

pub const Domain = @import("field_dialogue").Domain;
pub const Label = @import("field_dialogue").Label;

pub fn printableCharacter(ch: []const u8) bool {
    if (ch.len == 0 or ch.len > 4 or !std.unicode.utf8ValidateSlice(ch)) return false;
    if ((std.unicode.utf8ByteSequenceLength(ch[0]) catch return false) != ch.len) return false;
    const cp = std.unicode.utf8Decode(ch) catch return false;
    return cp >= 32 and !(cp >= 127 and cp <= 159);
}

pub const Font = struct {
    schema: []const u8,
    glyphs: []const Glyph,
    window: []const WindowPiece,

    // Filled by the optional field language pack. These rectangles belong to
    // its own texture; ASCII and window pieces continue to share the UI atlas.
    field_glyphs: []const Glyph = &.{},

    labels: []const Label = &.{},

    pub fn label(self: Font, domain: Domain, key: []const u8, fallback: []const u8) []const u8 {
        const wanted = Label{ .domain = domain, .key = key, .text = "" };
        const at = std.sort.lowerBound(Label, self.labels, wanted, struct {
            fn compare(a: Label, b: Label) std.math.Order {
                if (a.domain != b.domain) return std.math.order(@backingInt(a.domain), @backingInt(b.domain));
                return std.mem.order(u8, a.key, b.key);
            }
        }.compare);
        if (at < self.labels.len and self.labels[at].domain == domain and std.mem.eql(u8, self.labels[at].key, key))
            return self.labels[at].text;
        return fallback;
    }

    pub fn atlasGlyph(self: Font, ch: []const u8) ?Glyph {
        for (self.glyphs) |entry| if (std.mem.eql(u8, entry.character, ch)) return entry;
        return null;
    }

    pub fn isUtf8(self: Font) bool {
        return std.mem.eql(u8, self.schema, "suikoden-ui-font/2");
    }

    pub fn fieldGlyph(self: Font, ch: []const u8) ?Glyph {
        if (self.atlasGlyph(ch)) |g| return g;
        return self.localizedGlyph(ch);
    }

    pub fn localizedGlyph(self: Font, ch: []const u8) ?Glyph {
        const Order = struct {
            fn compare(key: []const u8, entry: Glyph) std.math.Order {
                return std.mem.order(u8, key, entry.character);
            }
        };
        const index = std.sort.binarySearch(Glyph, self.field_glyphs, ch, Order.compare) orelse return self.atlasGlyph(ch);
        return self.field_glyphs[index];
    }

    pub fn glyph(self: Font, byte: u8) ?Glyph {
        for (self.glyphs) |entry| if (entry.character.len == 1 and entry.character[0] == byte) return entry;
        return null;
    }

    pub fn piece(self: Font, role: WindowRole) ?WindowPiece {
        for (self.window) |entry| if (entry.role == role) return entry;
        return null;
    }

    pub fn validate(self: Font, atlas_width: i32, atlas_height: i32) !void {
        const utf8_mode = self.isUtf8();
        if ((!utf8_mode and !std.mem.eql(u8, self.schema, "suikoden-ui-font/1")) or
            (!utf8_mode and self.glyphs.len == 0) or self.glyphs.len > 1024 or self.window.len != 9)
        {
            return error.InvalidUiFont;
        }
        for (self.glyphs, 0..) |entry, index| {
            if (entry.field_font or !(printableCharacter(entry.character)) or entry.advance < 1 or entry.advance > 32 or (entry.rect == null) != std.mem.eql(u8, entry.character, " ")) return error.InvalidUiFont;
            if (entry.rect) |rect| if (rect.x < 0 or rect.y < 0 or rect.w <= 0 or rect.h <= 0 or rect.x + rect.w > atlas_width or rect.y + rect.h > atlas_height) return error.InvalidUiFont;
            for (self.glyphs[0..index]) |other| if (std.mem.eql(u8, entry.character, other.character)) return error.InvalidUiFont;
        }
        for (self.window, 0..) |entry, index| {
            const rect = entry.rect;
            if (rect.x < 0 or rect.y < 0 or rect.w <= 0 or rect.h <= 0 or rect.x + rect.w > atlas_width or rect.y + rect.h > atlas_height) return error.InvalidUiFont;
            for (self.window[0..index]) |other| if (entry.role == other.role) return error.InvalidUiFont;
        }
        for (std.enums.values(WindowRole)) |role| if (self.piece(role) == null) return error.InvalidUiFont;
    }
};

pub const ParsedFont = zon_load.Parsed(Font);

pub fn load(allocator: std.mem.Allocator, bytes: []const u8) !ParsedFont {
    const parsed = try zon_load.parseWire(Font, allocator, bytes, .{});
    errdefer parsed.deinit();
    if (parsed.value.field_glyphs.len != 0 or parsed.value.labels.len != 0) return error.InvalidUiFont;
    for (parsed.value.glyphs) |row| if (row.field_font) return error.InvalidUiFont;
    return parsed;
}
