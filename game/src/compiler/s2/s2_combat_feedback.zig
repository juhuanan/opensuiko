//! Read only the closed, ordinary action-program grammar from the actor's
//! own command table. Unsupported instructions leave that track unbound;
//! a malformed address/sequence is a data error, never an idle substitution.
const std = @import("std");
const form = @import("s2_ordinary_formations");
const feedback = form.feedback;
const art = @import("s2_sprite_sequence_source.zig");

fn word(d: []const u8, off: usize) !u32 {
    if (off > d.len or d.len - off < 4) return error.InvalidS2ActionTrack;
    return std.mem.readInt(u32, d[off..][0..4], .little);
}
fn groundPtr(d: []const u8, base: u32, off: usize) !usize {
    const v = try word(d, off);
    if (v < base or v & 3 != 0 or v - base >= d.len) return error.InvalidS2Ground;
    return v - base;
}
fn half(d: []const u8, off: usize) !u16 {
    if (off > d.len or d.len - off < 2) return error.InvalidS2ActionTrack;
    return std.mem.readInt(u16, d[off..][0..2], .little);
}
fn sign(d: []const u8, off: usize) !i16 {
    return @bitCast(try half(d, off));
}
fn mask(d: []const u8, pc: usize) !feedback.Mask {
    const direction = try half(d, pc + 2);
    const other = try half(d, pc + 4);
    if (direction > 1 or other > 1) return error.UnknownS2ActionTrack;
    return .{ .set = direction != 0, .other = other != 0, .bits = try half(d, pc + 6) };
}
fn track(a: std.mem.Allocator, d: []const u8, base: u32, table: usize, sprite: usize, n: usize, id: u8) !feedback.Track {
    if (id >= n) return error.UnknownS2ActionTrack;
    const raw = try word(d, table + 4 * @as(usize, id));
    if (raw < base or raw & 1 != 0) return error.InvalidS2ActionTrack;
    const start: u32 = raw - base;
    if (start >= d.len) return error.InvalidS2ActionTrack;
    // Bounds do not presume the entries themselves are sorted. Aliases are
    // common and a shared enemy program may precede the program directory.
    var bound = d.len;
    if (sprite > start) bound = sprite;
    if (table > start) bound = @min(table, bound);
    for (0..n) |ix| {
        const ptr = try word(d, table + 4 * ix);
        if (ptr < base or ptr & 1 != 0 or ptr - base >= d.len) return error.InvalidS2ActionTrack;
        if (ptr - base > start) bound = @min(bound, ptr - base);
    }
    const b = d[0..bound];
    var pc: usize = start;
    var steps: std.ArrayList(feedback.Step) = .empty;
    var clips: std.ArrayList(feedback.Sequence) = .empty;
    while (steps.items.len < 128) {
        const op = try half(b, pc);
        var width: u8 = 1;
        const cue: feedback.Cue = switch (op) {
            0, 1 => .{ .halt = @intCast(op) },
            3 => v: {
                width = 2;
                break :v .{ .delay = try half(b, pc + 2) };
            },
            9 => .wait_motion,
            10 => v: {
                width = 9;
                const mode = std.math.cast(u8, try half(b, pc + 2)) orelse return error.UnknownS2ActionTrack;
                if (mode != 6 and mode != 7 and !(id == 3 and mode == 5)) return error.UnknownS2ActionTrack;
                break :v .{ .motion = .{ .mode = mode, .ticks = try half(b, pc + 4), .offset = .{ try sign(b, pc + 6), try sign(b, pc + 8), try sign(b, pc + 10) }, .velocity = .{ try sign(b, pc + 12), try sign(b, pc + 14), try sign(b, pc + 16) } } };
            },
            12 => v: {
                width = 2;
                const seqid = std.math.cast(u8, try half(b, pc + 2)) orelse return error.UnknownS2ActionTrack;
                for (clips.items) |old| {
                    if (old.id == seqid) break;
                } else {
                    var clip = (try art.readSequence(d, base, sprite, seqid)).sequence;
                    clip.frames = try a.dupe(@TypeOf(clip.frames[0]), clip.frames);
                    try clips.append(a, clip);
                }
                break :v .{ .sequence = seqid };
            },
            13 => .wait_sequence,
            34, 35, 38 => v: {
                width = 4;
                const m = try mask(b, pc);
                if (op == 35 and id != 3) return error.UnknownS2ActionTrack;
                break :v switch (op) {
                    34 => .{ .signal = m },
                    35 => .{ .wait_signal = m },
                    else => .{ .busy = m },
                };
            },
            36 => v: {
                width = 3;
                if (try half(b, pc + 4) != 0 or try half(b, pc + 2) > 1) return error.UnknownS2ActionTrack;
                break :v .{ .handoff = try half(b, pc + 2) != 0 };
            },
            45 => v: {
                width = 2;
                break :v .{ .sound = try half(b, pc + 2) };
            },
            47 => v: {
                width = 6;
                const kind = try half(b, pc + 2);
                const script = try half(b, pc + 4);
                if (kind != 26 or script > 1) return error.UnknownS2ActionTrack;
                break :v .{ .particle = .{ .kind = @intCast(kind), .script = @intCast(script), .delay = std.math.cast(u8, try half(b, pc + 6)) orelse return error.UnknownS2ActionTrack, .offset = .{ try sign(b, pc + 8), try sign(b, pc + 10) } } };
            },
            else => return error.UnknownS2ActionTrack,
        };
        try steps.append(a, .{ .word = @intCast((pc - start) / 2), .cue = cue });
        pc += @as(usize, width) * 2;
        if (cue == .halt) {
            const result = feedback.Track{ .id = id, .source = start, .steps = try steps.toOwnedSlice(a), .clips = try clips.toOwnedSlice(a) };
            try result.validate();
            return result;
        }
    }
    return error.UnboundedS2ActionTrack;
}

fn tracks(a: std.mem.Allocator, d: []const u8, base: u32, table: usize, sprite: usize, count: usize) ![]const feedback.Track {
    if (count == 0 or count > 256 or table > d.len or count > (d.len - table) / 4) return error.InvalidS2ActionTrack;
    var rows: std.ArrayList(feedback.Track) = .empty;
    for ([_]u8{ 1, 3, 5 }) |id| {
        const result = track(a, d, base, table, sprite, count, id) catch |err| switch (err) {
            error.OutOfMemory => return err,
            // An unsupported/invalid optional program is absent, never a
            // fabricated idle. Other programs in the same bank remain usable.
            else => continue,
        };
        try rows.append(a, result);
    }
    try feedback.validateBank(rows.items, d.len);
    return rows.toOwnedSlice(a);
}

const Native = @import("s2_ordinary_formations");
const recipient = @import("s2_recipient_source.zig");
// C7D3C and C9F2C: source selector and rate belong to this enemy; both
// RESELECTION and sequence completion may affect the single shared cursor.
fn idleProgram(a: std.mem.Allocator, d: []const u8, base: u32, table: usize, sprite: usize, n: usize, id: u8) !feedback.IdleProgram {
    if (id >= n) return error.InvalidS2ActorSource;
    const raw = try word(d, table + 4 * @as(usize, id));
    if (raw < base or raw & 1 != 0) return error.InvalidS2ActorSource;
    const at: usize = raw - base;
    if (try half(d, at) != 12) return error.UnboundS2ResidentIdle;
    const seq = std.math.cast(u8, try half(d, at + 2)) orelse return error.UnboundS2ResidentIdle;
    var off = at + 4;
    var wait: ?u16 = null;
    if (try half(d, off) == 3) {
        wait = try half(d, off + 2);
        off += 4;
    }
    if (try half(d, off) != 13 or try half(d, off + 2) != 0) return error.UnboundS2ResidentIdle;
    const src = try art.readSequence(d, base, sprite, seq);
    if (src.sequence.loops) return error.UnboundS2ResidentIdle;
    var clip = src.sequence;
    clip.frames = try a.dupe(feedback.Frame, clip.frames);
    const out = feedback.IdleProgram{ .id = id, .source = @intCast(at), .row = @intCast(src.row_offset), .count = wait, .clip = clip };
    try out.validate(@intCast(d.len));
    return out;
}
fn idleBank(a: std.mem.Allocator, d: []const u8, base: u32, record: usize, table: usize, sprite: usize, n: usize) !feedback.EnemyIdle {
    const sel = d[record + 167];
    const rate = d[record + 168];
    if (rate > 100 or (sel != 0 and sel & 0xf0 != 0x80)) return error.UnboundS2ResidentIdle;
    return .{ .selector = sel, .rate = rate, .normal = try idleProgram(a, d, base, table, sprite, n, 0), .alternate = if (sel == 0) null else try idleProgram(a, d, base, table, sprite, n, sel & 15) };
}
pub fn enemy(a: std.mem.Allocator, data: []const u8, base: u32, region: u8, area: u8, record: usize, table: usize, sprite: usize) !?feedback.EnemyPrograms {
    // SLUS 800C7D3C+ constructs the actor from this exact record. Both
    // program and sprite references are physically checked, not actor IDs.
    if (record == 0 or record > data.len or data.len - record < 0xc0 or table > data.len or sprite > data.len or data.len - sprite < 32 or table & 3 != 0 or sprite & 3 != 0 or
        @as(u64, base) + table != try word(data, record + 0xb8) or @as(u64, base) + sprite != try word(data, record + 0xbc)) return error.StaleS2ActorPrograms;
    var end = data.len;
    if (sprite > table) end = sprite;
    var count: usize = 0;
    while (count < 128 and table <= end and count < (end - table) / 4) : (count += 1) {
        const w = try word(data, table + count * 4);
        if (w < base or w & 1 != 0 or w - base >= data.len) break;
        // A program can predate its directory or alias any other entry.
        // Never count words inside a following program as extra pointers.
        if (w - base > table) end = @min(end, w - base);
    }
    if (count == 0 or count == 128) return null;
    var entry: [5]?u32 = @splat(null);
    for (feedback.EnemyPrograms.slots, &entry) |id, *out| {
        if (id < count) out.* = (try word(data, table + 4 * @as(usize, id))) - base;
    }
    var e: feedback.EnemyPrograms = .{
        .lift = if (record < data.len and data.len - record > 0xa4) data[record + 0xa4] else return error.InvalidS2ActionTrack,
        .record = @intCast(record),
        .extent = @intCast(data.len),
        .binding = .{ .region = region, .area = area, .base = base, .table = @intCast(table), .sprite = @intCast(sprite), .count = @intCast(count), .entries = entry },
        .acts = try tracks(a, data, base, table, sprite, count),
        .recipient_program = recipient.indexedBefore(a, data, base, table, count, 8, sprite) catch |err| switch (err) {
            error.OutOfMemory => return err,
            else => null,
        },
        .knockout = recipient.indexedBefore(a, data, base, table, count, 7, sprite) catch |err| switch (err) {
            error.OutOfMemory => return err,
            else => null,
        },
    };
    e.idle = idleBank(a, data, base, record, table, sprite, count) catch |err| switch (err) {
        error.OutOfMemory => return err,
        else => null,
    };
    if (art.readSequence(data, base, sprite, 1)) |src| {
        var c = src.sequence;
        c.frames = try a.dupe(@TypeOf(c.frames[0]), c.frames);
        e.recipient_clip = c;
    } else |_| {}
    try e.checkOwner(region, area, @intCast(record), @intCast(sprite));
    return e;
}

// 800C7030/C6618..38 then D40E4: backdrop+20 -> +12 -> shot list+36 -> [0].
fn defaultShot(d: []const u8, base: u32, bg: usize) !@FieldType(form.Ground, "default_shot") {
    const display = try groundPtr(d, base, bg + 20);
    const setup = try groundPtr(d, base, display + 12);
    const table = try groundPtr(d, base, setup + 36);
    const entry = try groundPtr(d, base, table);
    const block = try groundPtr(d, base, entry + 4);
    var words: [9]i16 = undefined;
    for (&words, 0..) |*v, i| v.* = try sign(d, block + i * 2);
    return .{ .table = @intCast(table), .entry = @intCast(entry), .transform = @intCast(block), .flags = try word(d, entry), .channels = words };
}
// 800C6740: only the real compressed-copy surface, not a procedural grid.
fn readGround(a: std.mem.Allocator, d: []const u8, base: u32, bg: usize) !form.Ground {
    const flags = try word(d, bg);
    if (flags & 0x40 == 0 or flags & 0x30 == 0) return error.UnboundS2Ground;
    const section = try groundPtr(d, base, bg + 8);
    const block = try groundPtr(d, base, bg + 12);
    const w = try half(d, section);
    const h = try half(d, section + 2);
    if (w == 0 or h == 0 or w > 64 or h > 64 or try word(d, block) > 64 * 1024) return error.InvalidS2Ground;
    const decoded = try @import("compiler_shared").s2_lzss.decodeContainer(a, d, block);
    defer a.free(decoded.output);
    const count = (@as(usize, w) + 1) * (@as(usize, h) + 1);
    if (decoded.output.len != count * 8) return error.InvalidS2Ground;
    const verts = try a.alloc([3]i16, count);
    errdefer a.free(verts);
    var origin: ?u16 = null;
    for (verts, 0..) |*v, i| {
        for (v, 0..) |*n, k| n.* = try sign(decoded.output, i * 8 + k * 2);
        if (origin == null and v[0] == 0 and v[1] == 0) origin = @intCast(i);
    }
    const out: form.Ground = .{ .default_shot = defaultShot(d, base, bg) catch null, .source = @intCast(bg), .vertex_source = @intCast(block), .width = @intCast(w), .height = @intCast(h), .origin = origin orelse return error.InvalidS2Ground, .vertices = verts };
    try out.validate();
    return out;
}

// Visit each registered field overlay once; only the final physical profiles
// enter the output, not the transient lookup index.
pub const Family = struct {
    const Key = struct { region: u8, area: u8, record: u32 };
    rows: std.AutoHashMapUnmanaged(Key, feedback.EnemyPrograms) = .empty,

    grounds: std.AutoHashMapUnmanaged(Key, form.Ground) = .empty,
    backdrops: std.AutoHashMapUnmanaged(Key, u32) = .empty,

    pub const MaterialSink = struct { io: std.Io, scratch: std.mem.Allocator, dir: std.Io.Dir };
    pub fn observe(self: *Family, a: std.mem.Allocator, area: anytype, data: []const u8) !void {
        return self.observeMaterials(a, area, data, null);
    }
    pub fn observeMaterials(self: *Family, a: std.mem.Allocator, area: anytype, data: []const u8, output: ?MaterialSink) !void {
        const src = area.source orelse return;
        if (src.kind != .field or !src.loader_registered or area.status != .decoded or area.fault != null) return;
        for (area.encounters) |enc| {
            const desc = std.math.cast(u32, enc.source_offset orelse continue) orelse continue;
            const bg = groundPtr(data, src.load_base, desc) catch continue;
            const key = Key{ .region = area.region, .area = area.area, .record = @intCast(bg) };
            if (!self.grounds.contains(key)) {
                var ground = readGround(a, data, src.load_base, bg) catch |err| switch (err) {
                    error.OutOfMemory => return err,
                    else => continue,
                };
                if (output) |s| ground.material = try @import("s2_battle_backdrop.zig").produce(a, s.io, s.dir, data, src.load_base, area.region, area.area, ground);
                try self.grounds.put(a, key, ground);
            }
            try self.backdrops.put(a, .{ .region = area.region, .area = area.area, .record = desc }, @intCast(bg));
        }
        for (area.enemies) |e| {
            _ = Native.Enemy.fromSource(e) catch continue;
            var p = (try enemy(a, data, src.load_base, area.region, area.area, e.offset, e.actor_scripts_offset, e.sprite_offset)) orelse continue;
            if (output) |s| p.material = try @import("s2_battle_actor_material.zig").writeEnemy(s.io, s.scratch, a, s.dir, data, src.load_base, p);
            const entry = try self.rows.getOrPut(a, .{ .region = area.region, .area = area.area, .record = p.record });
            if (entry.found_existing) return error.DuplicateS2ActorPrograms;
            entry.value_ptr.* = p;
        }
    }
    pub fn bind(self: *const Family, a: std.mem.Allocator, old: Native.Catalog) !Native.Catalog {
        var out = old;
        const areas = try a.dupe(Native.Area, old.areas);
        for (areas) |*region| {
            const enemies = try a.dupe(Native.Enemy, region.enemies);
            for (enemies) |*e| {
                const p = self.rows.get(.{ .region = region.region, .area = region.area, .record = e.source_offset }) orelse continue;
                try p.checkOwner(region.region, region.area, e.source_offset, e.graphics_offset);
                e.programs = p;
            }
            const encounters = try a.dupe(Native.Encounter, region.encounters);
            var grounds: std.ArrayList(form.Ground) = .empty;
            for (encounters) |*enc| {
                const bg = self.backdrops.get(.{ .region = region.region, .area = region.area, .record = enc.source_offset }) orelse continue;
                enc.backdrop = bg;
                for (grounds.items) |g| {
                    if (g.source == bg) break;
                } else try grounds.append(a, self.grounds.get(.{ .region = region.region, .area = region.area, .record = bg }).?);
            }
            region.encounters = encounters;
            region.grounds = try grounds.toOwnedSlice(a);
            region.enemies = enemies;
        }
        out.areas = areas;
        try out.validate();
        return out;
    }
};

test "ordinary actor family binds distinct source formations and never substitutes a partial program" {
    const root = std.testing.environ.getAlloc(std.testing.allocator, "SUIKODEN_TEST_S2_ORDINARY_AREAS") catch |err| switch (err) {
        error.EnvironmentVariableMissing => return error.SkipZigTest,
        else => return err,
    };
    defer std.testing.allocator.free(root);
    var dir = try std.Io.Dir.cwd().openDir(std.testing.io, root, .{});
    defer dir.close(std.testing.io);
    const Bank = @import("s2_battle_encounters.zig").Bank;
    const Row = struct { name: []const u8, region: u8, area: u8, base: u32 = 0x8010dc50, extent: usize, ordinal: u8, record: u32, caps: [5]bool };
    // Two mixed/selectable fields, a late five-soldier layout, and two
    // unlike program families where keeping just the bound entries matters.
    for ([_]Row{
        .{ .name = "VC02.BIN", .region = 2, .area = 1, .extent = 297860, .ordinal = 1, .record = 0x42124, .caps = @splat(true) },
        .{ .name = "VD06.BIN", .region = 3, .area = 5, .extent = 297040, .ordinal = 4, .record = 0x3fbe8, .caps = @splat(true) },
        .{ .name = "VI03.BIN", .region = 8, .area = 2, .extent = 184036, .ordinal = 1, .record = 0x2aa24, .caps = @splat(true) },
        .{ .name = "VG02.BIN", .region = 6, .area = 1, .extent = 279276, .ordinal = 6, .record = 0x41e14, .caps = .{ false, true, false, false, true } },
        .{ .name = "VJ18.BIN", .region = 9, .area = 17, .base = 0x8015dc50, .extent = 178264, .ordinal = 4, .record = 0x27adc, .caps = .{ false, true, false, false, true } },
    }) |ex| {
        var ar = std.heap.ArenaAllocator.init(std.testing.allocator);
        defer ar.deinit();
        const a = ar.allocator();
        const bytes = try dir.readFileAlloc(std.testing.io, ex.name, a, .limited(1024 * 1024));
        try std.testing.expectEqual(ex.extent, bytes.len);
        const bank = (try Bank.open(bytes, ex.base)).?;
        const formation = try (try bank.encounter(1)).formation(ex.ordinal);
        const m = formation.slots[0].?;
        try std.testing.expectEqual(ex.record, m.record_offset);
        const programs = (try enemy(a, bytes, ex.base, ex.region, ex.area, m.record_offset, m.behavior_offset, m.sprite_offset)).?;
        const b = programs.binding.?;
        var caps = [5]bool{ false, false, false, programs.knockout != null, programs.recipient_program != null };
        for (programs.acts) |p| {
            const ix = std.mem.indexOfScalar(u8, &feedback.EnemyPrograms.slots, p.id).?;
            caps[ix] = true;
            try std.testing.expectEqual(p.source, try word(bytes, m.behavior_offset + 4 * @as(usize, p.id)) - ex.base);
        }
        try std.testing.expectEqual(ex.caps, caps);
        try std.testing.expect(programs.recipient_clip != null and programs.recipient_clip.?.id == 1);
        try std.testing.expectError(error.StaleS2ActorPrograms, programs.checkOwner(ex.region, ex.area + 1, ex.record, b.sprite));
        try std.testing.expectError(error.StaleS2ActorPrograms, enemy(a, bytes, ex.base, ex.region, ex.area, m.record_offset, m.behavior_offset + 4, m.sprite_offset));
        var cross = programs;
        cross.binding.?.entries[4] = b.entries[4].? + 2;
        try std.testing.expectError(error.StaleS2ActorPrograms, cross.validate());
        // Ordinary local tables never admit the external staged selector.
        try std.testing.expectError(error.NotAreaBattleSelector, bank.encounter(0xf0));
    }
}

test "ordinary actor family evade waits keep instruction boundaries and actual signal sense" {
    const c = feedback.Sequence{ .id = 3, .loops = false, .frames = &.{.{ .piece = 0, .duration = 2, .params = .{ 0, 0 } }} };
    const seq = feedback.Step{ .word = 0, .cue = .{ .sequence = 3 } };
    const wait = feedback.Step{ .word = 2, .cue = .{ .wait_signal = .{ .set = true, .other = true, .bits = 2 } } };
    var steps = [_]feedback.Step{ seq, wait, .{ .word = 6, .cue = .{ .halt = 0 } } };
    var t = feedback.Track{ .id = 3, .source = 16, .steps = &steps, .clips = &.{c} };
    try t.validate();
    steps[1].cue.wait_signal.set = false;
    try t.validate(); // native also waits for a clear mask
    steps[2].word = 5;
    try std.testing.expectError(error.InvalidS2ActionTrack, t.validate());
    steps[2].word = 6;
    steps[1].cue.wait_signal.bits = 0;
    try std.testing.expectError(error.UnboundS2ActionWait, t.validate());
    steps[1].cue.wait_signal.bits = 2;
    t.id = 1;
    try std.testing.expectError(error.UnboundS2ActionWait, t.validate());
}

// C9F2C..CA010 selects own P0 without a roll only for a neutral
// actor whose current selection flags are zero. Never infer P0 from P3.
fn neutralIdle(data: []const u8, tab: u32, count: u8, spr: u32) !?u32 {
    if (data.len < 18 or data[16] != 0 or data[17] != 0) return null;
    const pc = try word(data, tab);
    if (pc & 1 != 0 or pc < @as(u64, tab) + 4 * (@as(u64, count) + 1) or pc > data.len or data.len - pc < 8 or @as(u64, pc) + 8 > spr) return null;
    for ([_]u16{ 12, 0, 13, 0 }, 0..) |v, i| if (try half(data, pc + 2 * i) != v) return null;
    for (0..count) |i| {
        const off = try word(data, tab + 4 * i);
        if (off > pc and off - pc < 8) return null;
    }
    return pc;
}
test "neutral idle requires its actual bounded PLAY program and has no default for another selector" {
    var data: [96]u8 = @splat(0);
    std.mem.writeInt(u32, data[32..36], 48, .little);
    std.mem.writeInt(u32, data[36..40], 56, .little);
    data[48] = 12;
    data[52] = 13;
    try std.testing.expectEqual(@as(?u32, 48), try neutralIdle(&data, 32, 2, 76));
    data[16] = 0x81;
    try std.testing.expect(try neutralIdle(&data, 32, 2, 76) == null);
    data[16] = 0;
    data[17] = 1;
    try std.testing.expect(try neutralIdle(&data, 32, 2, 76) == null);
    data[17] = 0;
    data[54] = 1;
    try std.testing.expect(try neutralIdle(&data, 32, 2, 76) == null);
    data[54] = 0;
    try std.testing.expect(try neutralIdle(&data, 32, 2, 54) == null);
    data[36] = 52;
    try std.testing.expect(try neutralIdle(&data, 32, 2, 76) == null);
}

fn activeCorpse(a: std.mem.Allocator, body: []const u8, base: u32, data: []const u8, sprite: u32) !feedback.PartyCorpse {
    // C9DAC probes working KO bit 23 and dispatches EE6B8, where
    // the second instruction is original opcode 12, sequence 3.
    const vw = @import("compiler_shared").catalog.vword;
    for ([_][2]u32{
        .{ 0x800c9dac, 0x0c0324be }, .{ 0x800c9db0, 0x3c050080 },
        .{ 0x800c9dc4, 0x0c02fd64 }, .{ 0x800c9dc8, 0x24c6e6b8 },
        .{ 0x800ee6c0, 0x0003000c },
    }) |w| if (try vw(body, base, w[0]) != w[1]) return error.UnboundS2PartyCorpse;
    const source = try art.readSequence(data, 0, sprite, 3);
    var clip = source.sequence;
    clip.frames = try a.dupe(feedback.Frame, clip.frames);
    return .{ .row = @intCast(source.row_offset), .frames_at = try word(data, source.row_offset + 4), .clip = clip };
}

/// Bind only a currently supported combatant's actual active table extent.
/// 8008F5D4 selects this lookup for six normal slots. 8008F638 saves file+4;
/// the command directory and battle sprite are file+8/+12, NOT file+28.
pub fn active(a: std.mem.Allocator, exe: []const u8, entry: @import("compiler_shared").catalog.CatalogEntry, data: []const u8) !?feedback.ActivePrograms {
    const cid = try word(data, 4);
    if (cid != 1 and cid != 80) return null;
    if (entry.dir or !std.mem.startsWith(u8, entry.path, "CDROM/120_PLAY/") or entry.size != data.len or try word(data, 0) != 4 or exe.len < 2048 or !std.mem.eql(u8, exe[0..8], "PS-X EXE")) return error.StaleS2ActorPrograms;
    const base = try word(exe, 24);
    const length = try word(exe, 28);
    if (length > exe.len - 2048) return error.StaleS2ActorPrograms;
    const body = exe[2048..][0..length];
    const vw = @import("compiler_shared").catalog.vword;
    for ([_][2]u32{ .{ 0x8008f5d4, 0x2a420006 }, .{ 0x8008f5e0, 0x0c024094 }, .{ 0x80090250, 0x3c02800f }, .{ 0x80090254, 0x2443c7b0 }, .{ 0x80090270, 0x14820004 }, .{ 0x80090284, 0x24630008 } }) |s| if (try vw(body, base, s[0]) != s[1]) return error.StaleS2ActorPrograms;
    var found = false;
    for (0..84) |i| {
        const row: u32 = 0x800ec7b0 + 8 * @as(u32, @intCast(i));
        const id = try vw(body, base, row);
        const ptr = try vw(body, base, row + 4);
        if (ptr == 0) {
            if (id != 255 or !found) return error.StaleS2ActorPrograms;
            break;
        }
        if (id != cid) continue;
        if (found or try vw(body, base, ptr) != entry.size or try vw(body, base, try std.math.add(u32, ptr, 4)) != entry.lba) return error.StaleS2ActorPrograms;
        found = true;
    } else return error.StaleS2ActorPrograms;
    const tab = try word(data, 8);
    const spr = try word(data, 12);
    if (tab < 36 or tab & 3 != 0 or spr < 36 or spr & 3 != 0 or spr == try word(data, 28)) return error.StaleS2ActorPrograms;
    var end: usize = data.len;
    var count: u8 = 0;
    while (count < 128 and @as(usize, tab) + 4 * (@as(usize, count) + 1) <= end) : (count += 1) {
        const ptr = try word(data, tab + 4 * @as(usize, count));
        if (ptr == 0) break;
        if (ptr < @as(usize, tab) + 4 * (@as(usize, count) + 2) or ptr & 1 != 0 or ptr >= data.len) return error.StaleS2ActorPrograms;
        end = @min(end, ptr);
    } else return error.StaleS2ActorPrograms;
    if (count <= 3) return error.StaleS2ActorPrograms;
    const hit = try art.readSequence(data, 0, spr, 1);
    var clip = hit.sequence;
    clip.frames = try a.dupe(feedback.Frame, clip.frames);
    var anchors: std.ArrayList(feedback.child.Anchor) = .empty;
    for (clip.frames) |fr| {
        for (anchors.items) |prior| {
            if (prior.piece == fr.piece) break;
        } else {
            try anchors.append(a, try art.readAnchor(data, 0, spr, fr.piece));
        }
    }
    const p: feedback.ActivePrograms = .{ .corpse = try activeCorpse(a, body, base, data, spr), .hit_anchors = try anchors.toOwnedSlice(a), .neutral_idle = try neutralIdle(data, tab, count, spr), .cid = @intCast(cid), .lba = std.math.cast(u32, entry.lba) orelse return error.StaleS2ActorPrograms, .extent = @intCast(data.len), .table = tab, .sprite = spr, .count = count, .hit_row = @intCast(hit.row_offset), .hit_clip = clip, .evade_offset = try word(data, tab + 12), .evade = track(a, data, 0, tab, spr, count, 3) catch |err| switch (err) {
        error.UnknownS2ActionTrack, error.UnboundS2ActionMotion, error.UnboundS2ActionWait, error.UnboundS2ActionParticle => null,
        else => return err,
    } };
    try p.validate();
    return p;
}

// The index is a private receipt from the full-disc loader/ISO join:
// one "area-id region area load-base registered(0/1)" row per field BIN.
// Exercise the actual normal writer, not just the hand-picked visual cases.
test "additive battle material leaves the complete original ordinary corpus unchanged" {
    const a = std.testing.allocator;
    const io = std.testing.io;
    const root = std.testing.environ.getAlloc(a, "SUIKODEN_TEST_S2_ORDINARY_AREAS") catch |err| switch (err) {
        error.EnvironmentVariableMissing => return error.SkipZigTest,
        else => return err,
    };
    defer a.free(root);
    const index = std.testing.environ.getAlloc(a, "SUIKODEN_TEST_S2_MATERIAL_INDEX") catch |err| switch (err) {
        error.EnvironmentVariableMissing => return error.SkipZigTest,
        else => return err,
    };
    defer a.free(index);
    const text = try std.Io.Dir.cwd().readFileAlloc(io, index, a, .limited(32000));
    defer a.free(text);
    var dir = try std.Io.Dir.cwd().openDir(io, root, .{});
    defer dir.close(io);
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const src = @import("s2_battle_sources.zig");
    var totals: struct { fields: usize = 0, registered: usize = 0, decoded: usize = 0, profiles: usize = 0, materials: usize = 0, grounds: usize = 0, backdrops: usize = 0, native_tiles: usize = 0, admitted_areas: usize = 0, admitted_selectors: usize = 0, admitted_profiles: usize = 0, admitted_variants: usize = 0 } = .{};
    var checked_negative = false;
    var lines = std.mem.tokenizeScalar(u8, text, '\n');
    while (lines.next()) |line| {
        var cols = std.mem.tokenizeScalar(u8, line, ' ');
        const fnm = cols.next() orelse return error.InvalidS2AreaIndex;
        if (fnm.len != 4 or fnm[0] != 'V') return error.InvalidS2AreaIndex;
        const reg = try std.fmt.parseInt(u8, cols.next() orelse return error.InvalidS2AreaIndex, 10);
        const num = try std.fmt.parseInt(u8, cols.next() orelse return error.InvalidS2AreaIndex, 10);
        const base = try std.fmt.parseInt(u32, cols.next() orelse return error.InvalidS2AreaIndex, 10);
        const registered = try std.fmt.parseInt(u1, cols.next() orelse return error.InvalidS2AreaIndex, 10) != 0;
        if (cols.next() != null) return error.InvalidS2AreaIndex;
        var heap = std.heap.ArenaAllocator.init(a);
        defer heap.deinit();
        const local = heap.allocator();
        var name: [8]u8 = undefined;
        const raw = try dir.readFileAlloc(io, try std.fmt.bufPrint(&name, "{s}.BIN", .{fnm}), local, .limited(2 * 1024 * 1024));
        var bank = try src.decode(local, reg, num, fnm, raw, base);
        bank.source = .{ .kind = .field, .disc_path = fnm, .load_base = base, .loader_registered = registered };
        totals.fields += 1;
        totals.registered += @intFromBool(registered);
        totals.decoded += @intFromBool(registered and bank.status == .decoded);
        var baseline: Family = .{};
        var new: Family = .{};
        try baseline.observe(local, bank, raw);
        try new.observeMaterials(local, bank, raw, .{ .io = io, .dir = tmp.dir, .scratch = a });
        try std.testing.expectEqual(baseline.rows.count(), new.rows.count());
        try std.testing.expectEqual(baseline.grounds.count(), new.grounds.count());
        var rows = new.rows.iterator();
        while (rows.next()) |entry| {
            var got = entry.value_ptr.*;
            if (got.material != null) totals.materials += 1;
            totals.profiles += 1;
            got.material = null;
            try std.testing.expectEqualDeep(baseline.rows.get(entry.key_ptr.*).?, got);
        }
        var gs = new.grounds.iterator();
        while (gs.next()) |entry| {
            var got = entry.value_ptr.*;
            if (got.material) |m| {
                try m.checkGround(got.source, got.width, got.height);
                totals.backdrops += 1;
                totals.native_tiles += @intFromBool(m.native_cells != null);
            }
            totals.grounds += 1;
            got.material = null;
            try std.testing.expectEqualDeep(baseline.grounds.get(entry.key_ptr.*).?, got);
        }
        const catalog = try src.ordinaryFormations(local, &.{bank});
        const before = try baseline.bind(local, catalog);
        const after = try new.bind(local, catalog);
        try std.testing.expectEqual(before.areas.len, after.areas.len);
        for (before.areas, after.areas) |old, current| {
            try std.testing.expectEqualDeep(old.encounters, current.encounters);
            totals.admitted_areas += 1;
            totals.admitted_selectors += old.encounters.len;
            totals.admitted_profiles += old.enemies.len;
            for (old.encounters) |en| totals.admitted_variants += en.variants.len;
        }
        if (reg == 1 and num == 16) {
            const p = baseline.rows.get(.{ .region = reg, .area = num, .record = 0x34e34 }) orelse return error.MissingSourceControl;
            const m = new.rows.get(.{ .region = reg, .area = num, .record = 0x34e34 }).?.material orelse return error.MissingSourceControl;
            const bg = baseline.grounds.get(.{ .region = reg, .area = num, .record = 0x294ec }) orelse return error.MissingSourceControl;
            try rejectUnsupportedMaterial(io, a, local, tmp.dir, raw, base, p, m, bg);
            checked_negative = true;
        }
    }
    std.debug.print("additive battle presentation audit {any}; existing selection/programs/terrain and exact weighted rows preserved\n", .{totals});
    try std.testing.expect(totals.fields == 233 and totals.materials >= 5 and totals.backdrops >= 2 and checked_negative);
}
fn rejectUnsupportedMaterial(io: std.Io, a: std.mem.Allocator, arena: std.mem.Allocator, dir: std.Io.Dir, original: []const u8, base: u32, p: feedback.EnemyPrograms, m: form.actor_material.Material, ground: form.Ground) !void {
    const actor = @import("s2_battle_actor_material.zig");
    const backdrop = @import("s2_battle_backdrop.zig");
    // Lose only an otherwise-known format's first subpiece (bad CLUT index).
    // A valid numerical enemy and its genuine tracks do not require those pixels.
    const broken = try arena.dupe(u8, original);
    const row = try groundPtr(broken, base, p.binding.?.sprite + 24);
    const part = try groundPtr(broken, base, row + 8);
    broken[part + 9] = 255;
    var blocked = try dir.createDirPathOpen(io, "negative", .{});
    defer blocked.close(io);
    try std.testing.expect((try actor.writeEnemy(io, a, arena, blocked, broken, base, p)) == null);
    const b = p.binding.?;
    const altered = (try enemy(arena, broken, base, b.region, b.area, p.record, b.table, b.sprite)) orelse return error.MissingSourceControl;
    try std.testing.expectEqualDeep(p, altered);
    var name: [96]u8 = undefined;
    const path = try m.identity.filename(&name);
    try std.testing.expectError(error.FileNotFound, blocked.access(io, path, .{}));
    try std.testing.expectError(error.OutOfMemory, actor.writeEnemy(io, std.testing.failing_allocator, arena, blocked, original, base, p));
    // A real write failure cannot be converted into an optional omission.
    try blocked.createDirPath(io, path);
    try std.testing.expectError(error.IsDir, actor.writeEnemy(io, a, arena, blocked, original, base, p));
    var wrong = ground;
    wrong.width -= 1;
    try std.testing.expect((try backdrop.produce(arena, io, blocked, original, base, p.binding.?.region, p.binding.?.area, wrong)) == null);
    var bpath: [64]u8 = undefined;
    const bf = try std.fmt.bufPrint(&bpath, "backdrop-{d}-{d}-{x}.bin", .{ p.binding.?.region, p.binding.?.area, ground.source });
    try std.testing.expectError(error.FileNotFound, blocked.access(io, bf, .{}));
    try std.testing.expectError(error.OutOfMemory, backdrop.produce(std.testing.failing_allocator, io, blocked, original, base, b.region, b.area, ground));
    try blocked.createDirPath(io, bf);
    try std.testing.expectError(error.IsDir, backdrop.produce(arena, io, blocked, original, base, b.region, b.area, ground));
}
