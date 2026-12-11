//! Bind fan-patched PS1 field messages to the clean campaign's controls.
//! The pack carries only replacements with a corroborating use in both scripts.
const std = @import("std");
const catalog = @import("catalog.zig");
const disc = @import("disc.zig");
const ps1 = @import("ps1_release.zig");
const region = @import("region.zig");
const dialogue = @import("field_tokens.zig");
const Reference = @import("field_message.zig").Reference;
const pairs = @import("field_message_pairs.zig");
const events = @import("field_events");
const Token = @import("field_ast.zig").Token;
const Charmap = @import("text.zig").Charmap;
const Translation = events.Translation;
const Allocator = std.mem.Allocator;

fn replacementRuns(a: Allocator, original: []const Token, translated: []const Token, font: []const events.Localization.Glyph) !?[]const []const u8 {
    var out: std.ArrayList([]const u8) = .empty;
    var left: usize = 0;
    var right: usize = 0;
    var page_bytes: usize = 0;
    if (translated.len > 4096 or dialogue.equalTokens(original, translated)) return null;
    while (left < original.len and right < translated.len) {
        const token = original[left];
        if (token.kind != translated[right].kind) return null;
        if (token.kind == .glyph) {
            while (left < original.len and original[left].kind == .glyph) left += 1;
            var run: std.ArrayList(u8) = .empty;
            while (right < translated.len and translated[right].kind == .glyph) : (right += 1) {
                const ch = translated[right].text orelse return null;
                if (ch.len == 1) {
                    // The 73 stock UI glyphs (space, letters, digits and punctuation).
                    if (!std.ascii.isAlphanumeric(ch[0]) and std.mem.indexOfScalar(u8, " :'&,.!?[]-", ch[0]) == null) return null;
                } else {
                    for (font) |cell| {
                        if (std.mem.eql(u8, cell.character, ch)) break;
                    } else return null;
                }
                try run.appendSlice(a, ch);
            }
            page_bytes += run.items.len;
            try out.append(a, run.items);
        } else {
            if (token.value != translated[right].value) return null;
            switch (token.kind) {
                .page => page_bytes = 0,
                .newline => page_bytes += 1,
                .player_name => page_bytes += @import("field").game_state.Member.max_name_bytes,
                else => {},
            }
            left += 1;
            right += 1;
        }
        if (page_bytes > 4096) return null;
    }
    if (left != original.len or right != translated.len or out.items.len == 0) return null;
    return out.items;
}

const Candidate = struct {
    runs: ?[]const []const u8 = null,
    conflict: bool = false,

    fn record(self: *Candidate, runs: ?[]const []const u8) void {
        const next = runs orelse {
            self.conflict = true;
            return;
        };
        if (self.runs) |prior| {
            if (prior.len != next.len) {
                self.conflict = true;
                return;
            }
            for (prior, next) |x, y| if (!std.mem.eql(u8, x, y)) {
                self.conflict = true;
                return;
            };
        } else self.runs = next;
    }
};

const Area = struct { clean: []const u8, localized: []const u8 };

fn roomRows(arena: Allocator, scratch: Allocator, room: events.BattleRooms.Room, area: Area, main: []const u8, layout: ps1.MainLayout, map: *const Charmap, font: []const events.Localization.Glyph) ![]const Translation.Entry {
    const texts = (room.dialogue orelse return &.{}).texts;
    const number = room.population.source.room;
    const er = (try region.roomRecord(area.clean, number)) orelse return &.{};
    const tr = (try region.roomRecord(area.localized, number)) orelse return &.{};
    const actors = try region.roomEntities(scratch, area.clean, er);
    const others = try region.roomEntities(scratch, area.localized, tr);
    const candidates = try scratch.alloc(Candidate, texts.len);
    @memset(candidates, .{});
    var indices = std.StringHashMap(usize).init(scratch);
    for (texts, 0..) |t, i| try indices.put(t.id, i);
    for (room.content.programs) |program| {
        const confirmed = try scratch.alloc(bool, program.commands.len);
        @memset(confirmed, false);
        witness: {
            if (program.entity >= actors.len) break :witness;
            const other = region.counterpart(program.entity, actors, others) orelse break :witness;
            const lines = try pairs.match(scratch, area.clean, area.localized, .{
                .en = actors[program.entity].stream_offsets[2] orelse break :witness,
                .ja = other.stream_offsets[2] orelse break :witness,
            });
            for (lines) |pair| {
                const clean_ref = Reference.fromRow(pair.english) catch continue;
                const record = clean_ref.englishRecord(area.clean, er, main, layout) catch continue;
                const original = dialogue.decodeTextTokens(scratch, record.bytes, record.start) catch |err| switch (err) {
                    error.OutOfMemory => return err,
                    else => continue,
                };
                const runs: ?[]const []const u8 = read: {
                    const ref = Reference.fromRow(pair.japanese) catch break :read null;
                    if (ref != .overlay) break :read null;
                    const pos = ref.overlay.resolve(area.localized, tr) catch break :read null;
                    const tokens = dialogue.decodeMappedTokens(scratch, area.localized, pos, map) catch |err| switch (err) {
                        error.OutOfMemory => return err,
                        else => break :read null,
                    };
                    break :read try replacementRuns(scratch, original, tokens, font);
                };
                for (program.commands, 0..) |cmd, ci| {
                    if (cmd.kind != .text) continue;
                    const i = indices.get(cmd.text orelse continue) orelse continue;
                    const expected = room.content.text(texts[i].id) orelse continue;
                    if (!dialogue.equalTokens(expected.tokens, original)) continue;
                    candidates[i].record(runs);
                    confirmed[ci] = true;
                }
            }
        }
        for (program.commands, confirmed) |cmd, ok| {
            if (ok or cmd.kind != .text) continue;
            if (indices.get(cmd.text orelse continue)) |i| candidates[i].conflict = true;
        }
    }
    var result: std.ArrayList(Translation.Entry) = .empty;
    for (texts, candidates) |t, candidate| {
        if (candidate.conflict) continue;
        const replacement = candidate.runs orelse continue;
        const runs = try arena.alloc([]const u8, replacement.len);
        for (replacement, runs) |raw, *saved| saved.* = try arena.dupe(u8, raw);
        try result.append(arena, .{ .id = t.id, .runs = runs });
    }
    return result.items;
}

pub fn rooms(ctx: disc.Context, base: events.BattleRooms.Packet, reference_path: []const u8, translated: *disc.Image, entries: []const catalog.CatalogEntry, map: *const Charmap, font: []const events.Localization.Glyph) ![]const Translation.Room {
    const a = ctx.allocator;
    var reference = try disc.resolve(ctx, reference_path);
    defer reference.close(ctx.io);
    reference.allow_patched = false;
    const originals = try catalog.readCatalog(ctx.io, a, &reference);
    const exe = try ps1.executables(ctx.io, a, &reference, originals);
    defer exe.deinit(a);
    const layout = try ps1.MainLayout.forRelease(exe.profile.id);
    var out: std.ArrayList(Translation.Room) = .empty;
    var n: usize = 0;
    for (originals) |entry| {
        for (base.rooms) |room| {
            if (room.dialogue != null and std.mem.eql(u8, room.population.source.file, entry.path)) break;
        } else continue;
        const other = catalog.findEntry(entries, entry.path) catch continue;
        var temp = std.heap.ArenaAllocator.init(std.heap.page_allocator);
        defer temp.deinit();
        const area = Area{ .clean = try reference.extract(ctx.io, temp.allocator(), entry.lba, entry.size), .localized = try translated.extract(ctx.io, temp.allocator(), other.lba, other.size) };
        const hash = catalog.sha256Hex(area.clean);
        for (base.rooms) |room| {
            if (room.dialogue == null or !std.mem.eql(u8, room.population.source.file, entry.path)) continue;
            if (!std.mem.eql(u8, room.population.source.sha256, &hash)) return error.FieldSourceMismatch;
            var scratch = std.heap.ArenaAllocator.init(std.heap.page_allocator);
            defer scratch.deinit();
            const rows = try roomRows(a, scratch.allocator(), room, area, exe.main.body, layout, map, font);
            if (rows.len == 0) continue;
            try out.append(a, .{ .id = room.room, .texts = rows });
            n += rows.len;
        }
    }
    if (n == 0) return error.NoMatchingFieldDialogue;
    std.log.info("Exported {d} verified field texts in {d} rooms", .{ n, out.items.len });
    return out.items;
}
