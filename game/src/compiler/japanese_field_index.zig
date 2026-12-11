//! Replay the checked cross-edition bindings using only the selected Japan
//! 1.1 disc and the installed field program. The index describes locations.
const std = @import("std");
const catalog = @import("catalog.zig");
const disc = @import("disc.zig");
const ps1 = @import("ps1_release.zig");
const region = @import("region.zig");
const dialogue = @import("japanese_dialogue.zig");
const jp = @import("japanese_text.zig");
const binding = @import("japanese_field_binding.zig");
const events = @import("field_events");
const Locale = events.Localization;
const Allocator = std.mem.Allocator;
pub const Op = enum { line, choice, speaker, carrying, item, money };
pub const Index = struct {
    schema: []const u8,
    field_sha256: []const u8,
    compatible_field_sha256: []const []const u8 = &.{},
    rooms: []const Room,
    pub const Room = struct { room: u16, overlay_sha256: []const u8, texts: []const Entry };
    pub const Entry = struct { text: u16, op: Op, count: u8 = 0, origins: []const Locale.Origin };

    pub fn entry(a: Allocator, text: usize, op: Op, count: u8, origins: []const Locale.Origin) !Entry {
        return .{ .text = @intCast(text), .op = op, .count = count, .origins = try a.dupe(Locale.Origin, origins) };
    }
};

const Source = struct {
    main: []const u8,
    common: []const dialogue.Entry,
    speakers: std.AutoHashMap(usize, []const u8),
    overlay: dialogue.Overlay,
    bytes: []const u8,
    actors: []const region.Entity,

    fn line(self: Source, loc: Locale.Origin) ![]const jp.DialogueToken {
        if (loc.file == .main) {
            for (self.common) |e| if (e.offset == loc.offset) return e.tokens;
        } else for (self.overlay.banks) |bank| {
            for (bank.entries) |e| if (e.offset == loc.offset) return e.tokens;
        }
        return error.JapaneseMessageLocationMismatch;
    }

    fn read(self: Source, a: Allocator, row: Index.Entry) ![]const jp.DialogueToken {
        const n = row.origins.len;
        if (n == 0 or n > 5) return error.InvalidJapaneseFieldIndex;
        const first = row.origins[0];
        switch (row.op) {
            .line => {
                if (n != 1) return error.InvalidJapaneseFieldIndex;
                return self.line(first);
            },
            .choice => {
                var lines: [5][]const jp.DialogueToken = undefined;
                for (row.origins, 0..) |loc, i| lines[i] = try self.line(loc);
                const rows = try binding.choiceRows(a, lines[0..n]);
                if (row.count == 0 or row.count > rows.len) return error.InvalidJapaneseChoice;
                return binding.joinRows(a, rows[0..row.count]);
            },
            .speaker => {
                if (first.file != .main or n != 1 or row.count > 1) return error.InvalidJapaneseFieldIndex;
                const name = self.speakers.get(first.offset) orelse return error.MissingJapaneseSpeaker;
                const tokens = [_]jp.DialogueToken{ .{ .text = name }, .newline };
                return a.dupe(jp.DialogueToken, tokens[0 .. 1 + @as(usize, row.count)]);
            },
            .carrying => {
                if (n != 1 or self.common.len == 0 or first.file != .main or first.offset != self.common[0].offset) return error.InvalidJapaneseFieldIndex;
                const line_tokens = try self.line(first);
                if (line_tokens.len < 2 or line_tokens[1] != .newline) return error.InvalidCommonDialogue;
                return line_tokens[0..1];
            },
            .item, .money => {
                if (n != 2 or row.origins[1].file != .main or self.common.len < 5) return error.InvalidJapaneseFieldIndex;
                var units: std.ArrayList(jp.DialogueToken) = .empty;
                const suffix: usize = if (row.op == .item) item: {
                    if (first.file != .main or first.offset > self.main.len or self.main.len - first.offset < 0x16) return error.InvalidJapaneseFieldIndex;
                    const antique = try catalog.readU16(self.main, first.offset + 0x14) & 0x7000 != 0;
                    if (!antique) try units.append(a, .{ .text = try jp.itemName(a, self.main[first.offset..][0..16]) });
                    break :item if (antique) 3 else 2;
                } else money: {
                    if (first.file != .overlay) return error.InvalidJapaneseFieldIndex;
                    for (self.actors) |actor| {
                        if (actor.stream_offsets[2] != first.offset) continue;
                        const reward = @import("field.zig").discoveredMoneyChest(self.bytes, actor) orelse continue;
                        try units.append(a, .{ .text = try std.fmt.allocPrint(a, "{d}", .{reward.amount}) });
                        break :money 4;
                    }
                    return error.MissingJapaneseReward;
                };
                if (row.origins[1].offset != self.common[suffix].offset) return error.InvalidJapaneseFieldIndex;
                try units.appendSlice(a, self.common[suffix].tokens);
                return units.items;
            },
        }
    }
};

pub fn compile(ctx: disc.Context, path: []const u8, base: events.BattleRooms.Packet, field_bytes: []const u8) !Locale {
    const a = ctx.allocator;
    try base.validateSchemas();
    const raw_index = try std.Io.Dir.cwd().readFileAlloc(ctx.io, path, a, .limited(4 * 1024 * 1024));
    const index = try @import("zon_load").parseFromSliceLeaky(Index, a, raw_index, .{});
    if (!std.mem.eql(u8, index.schema, "suikoden-japanese-field-bindings/1")) return error.InvalidJapaneseFieldIndex;
    const digest = catalog.sha256Hex(field_bytes);
    if (!std.mem.eql(u8, index.field_sha256, &digest)) {
        for (index.compatible_field_sha256) |other| {
            if (std.mem.eql(u8, other, &digest)) break;
        } else return error.FieldSourceMismatch;
    }
    var image = try disc.resolve(ctx, null);
    defer image.close(ctx.io);
    const entries = try catalog.readCatalog(ctx.io, a, &image);
    const exe = try ps1.executables(ctx.io, a, &image, entries);
    defer exe.deinit(a);
    if (exe.profile.id != .japan_1_1) return error.UnsupportedDialogueRelease;
    const packet = try dialogue.compile(ctx.io, a, &image, entries);
    var speakers = std.AutoHashMap(usize, []const u8).init(a);
    for (try binding.speakerNames(a, exe.main.body)) |maybe| if (maybe) |name| try speakers.put(name.offset, name.bytes);
    var rooms: std.ArrayList(Locale.Room) = .empty;
    var count: usize = 0;
    for (packet.overlays) |overlay| {
        var area = std.heap.ArenaAllocator.init(std.heap.page_allocator);
        defer area.deinit();
        const scratch = area.allocator();
        const bytes = try image.extract(ctx.io, scratch, overlay.lba, overlay.size);
        for (index.rooms) |locations| {
            if (locations.room >= base.rooms.len) return error.InvalidJapaneseFieldIndex;
            const room = base.rooms[locations.room];
            if (!std.mem.eql(u8, room.population.source.file, overlay.path)) continue;
            if (!std.mem.eql(u8, locations.overlay_sha256, overlay.sha256)) return error.FieldSourceMismatch;
            const record = try region.roomRecord(bytes, room.population.source.room) orelse return error.MissingJapaneseRoom;
            const src = Source{ .main = exe.main.body, .common = packet.common.entries, .speakers = speakers, .overlay = overlay, .bytes = bytes, .actors = try region.roomEntities(scratch, bytes, record) };
            const data = room.dialogue orelse return error.InvalidJapaneseFieldIndex;
            const texts = try a.alloc(Locale.Entry, locations.texts.len);
            for (locations.texts, texts) |row, *result| {
                if (row.text >= data.texts.len) return error.InvalidJapaneseFieldIndex;
                result.* = .{ .id = data.texts[row.text].id, .origins = row.origins, .tokens = try binding.localized(a, try src.read(scratch, row)) };
            }
            count += texts.len;
            try rooms.append(a, .{ .id = room.room, .file = overlay.path, .lba = overlay.lba, .sha256 = overlay.sha256, .texts = texts });
        }
    }
    if (count == 0 or rooms.items.len != index.rooms.len) return error.MissingJapaneseRoom;
    std.log.info("{d} field texts in {d} rooms from the Japanese disc", .{ count, rooms.items.len });
    return binding.assemble(a, exe, field_bytes, rooms.items);
}
