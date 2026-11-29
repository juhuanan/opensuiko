//! Disc-owned inputs to the existing bounded VZ7 ending. Curated roster,
//! admission, callback policies and runtime presentation are not generated here.
const std = @import("std");
const catalog = @import("catalog.zig");
const disc = @import("disc.zig");
const text = @import("text.zig");
const zon = @import("zon_fmt.zig");

const base = 0x80010000;
const path = "DATA/15_AREA.Z/VZ7.BIN";
const sha = "746c1b94ec68dc34bdd3260d630ff624452c018715802dfe6393a110008d92b3";

const Entry = struct { character_id: u8, control: u8 };
const Message = struct { effect: u32, message_offset: usize, message_bytes: usize, message_sha256: []const u8, text: []const u8 };
pub const Contribution = struct {
    schema: []const u8 = "suikoden-ending-source/1",
    source: catalog.CatalogEntry,
    source_sha256: []const u8,
    source_order_sha256: []const u8,
    entries: [108]Entry,
    effect_table: [113]u32,
    special_table0: [113]u16,
    special_table1: [113]u16,
    death_effects: [16]u32,
    bounded_ending: Message,
};

fn span(raw: []const u8, at: usize, len: usize) ![]const u8 {
    if (at > raw.len or len > raw.len - at) return error.TruncatedEndingSource;
    return raw[at..][0..len];
}

fn decode(allocator: std.mem.Allocator, raw: []const u8, source: catalog.CatalogEntry) !Contribution {
    const source_order = try span(raw, 0x28e4, 108);
    const controls = try span(raw, 0x626c8, 108);
    var out: Contribution = .{
        .source = source,
        .source_sha256 = try zon.sha256HexAlloc(allocator, raw),
        .source_order_sha256 = try zon.sha256HexAlloc(allocator, source_order),
        .entries = undefined,
        .effect_table = undefined,
        .special_table0 = undefined,
        .special_table1 = undefined,
        .death_effects = undefined,
        .bounded_ending = undefined,
    };
    var seen: [108]bool = @splat(false);
    for (source_order, controls, &out.entries) |code, control, *entry| {
        if (code >= seen.len or seen[code]) return error.InvalidEndingSourceOrder;
        seen[code] = true;
        entry.* = .{ .character_id = code, .control = control };
    }
    const specials = try span(raw, 0x624f0, 4 * out.special_table0.len);
    for (&out.effect_table, &out.special_table0, &out.special_table1, 0..) |*effect, *first, *second, i| {
        effect.* = try catalog.readU32(raw, 0x62504 + i * 4);
        first.* = specials[i * 4];
        second.* = specials[i * 4 + 1];
    }
    for (&out.death_effects, 0..) |*effect, i| effect.* = try catalog.readU32(raw, 0x624cc + i * 4);
    if (out.entries[0].character_id != 8 or out.entries[0].control != 0 or out.effect_table[0] != 0x80071024)
        return error.UnsupportedEndingMessageBinding;
    const at = try catalog.toOffset(base, out.effect_table[0], raw.len);
    const bytes = try span(raw, at, 52);
    const end = std.mem.indexOfScalar(u8, bytes, 0) orelse return error.UnterminatedEndingMessage;
    if (end + 1 != bytes.len) return error.InvalidEndingMessageBoundary;
    out.bounded_ending = .{
        .effect = out.effect_table[0],
        .message_offset = at,
        .message_bytes = bytes.len,
        .message_sha256 = try zon.sha256HexAlloc(allocator, bytes),
        .text = try text.decodeText(allocator, bytes, 0),
    };
    return out;
}

pub fn compile(io: std.Io, allocator: std.mem.Allocator, image: *disc.Image, entries: []const catalog.CatalogEntry) !Contribution {
    const entry = try catalog.findEntry(entries, path);
    if (entry.lba != 180332 or entry.size != 444284) return error.UnsupportedEndingSource;
    const raw = try image.extract(io, allocator, entry.lba, entry.size);
    defer allocator.free(raw);
    const result = try decode(allocator, raw, entry);
    if (!std.mem.eql(u8, result.source_sha256, sha)) return error.UnsupportedEndingSource;
    return result;
}

test "ending decoder refuses incomplete table bounds" {
    try std.testing.expectError(error.TruncatedEndingSource, decode(std.testing.allocator, "", .{
        .path = path,
        .lba = 180332,
        .size = 444284,
    }));
}
