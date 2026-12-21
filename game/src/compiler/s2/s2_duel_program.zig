//! Compiler-only retail S2 duel inspection. Resolve the SLUS selector, then
//! the IPRG's actual IDAT read (or its already-resident root). No name pairing,
//! S1 matchup rules, campaign state mutation, graphics extraction or source text in the packet.
const std = @import("std");
const wire = @import("s2_duel_wire");
const catalog = @import("compiler_shared").catalog;
const routes = @import("s2_battle_routes.zig");
const text = @import("s2_text.zig");

const Error = error{ InvalidDuelSource, UnboundDuelProgram, InvalidDuelMaterial, InvalidDuelChoices };
const Source = struct {
    bytes: []const u8,
    base: u32,
    fn span(s: Source, p: usize, n: usize) Error![]const u8 {
        if (p > s.bytes.len or n > s.bytes.len - p) return error.InvalidDuelSource;
        return s.bytes[p..][0..n];
    }
    fn word(s: Source, p: usize) Error!u32 {
        if (p & 3 != 0) return error.InvalidDuelSource;
        return std.mem.readInt(u32, (try s.span(p, 4))[0..4], .little);
    }
    fn half(s: Source, p: usize) Error!u16 {
        return std.mem.readInt(u16, (try s.span(p, 2))[0..2], .little);
    }
    fn offset(s: Source, addr: u32, n: usize) Error!usize {
        if (addr < s.base) return error.InvalidDuelSource;
        const p: usize = addr - s.base;
        _ = try s.span(p, n);
        return p;
    }
    fn ptr(s: Source, p: usize, n: usize) Error!usize {
        return s.offset(try s.word(p), n);
    }
    fn is(s: Source, p: usize, words: []const u32) Error!bool {
        for (words, 0..) |w, i| if (try s.word(p + i * 4) != w) return false;
        return true;
    }
    // lui reg, constant; addiu reg,reg, signed OR sw value,disp(reg).
    fn address(s: Source, hi: usize, lo: usize, hi_op: u16, lo_op: u16) Error!u32 {
        const a = try s.word(hi);
        const b = try s.word(lo);
        if (a >> 16 != hi_op or b >> 16 != lo_op) return error.UnboundDuelProgram;
        const imm: i16 = @bitCast(@as(u16, @truncate(b)));
        return (a << 16) +% @as(u32, @bitCast(@as(i32, imm)));
    }
};

const idat_base = 0x8002b000;
const Load = union(enum) { disk: catalog.CatalogEntry, embedded: usize };

/// 80090300..800903FC selects the IPRG buffer separately from the file
/// descriptor. Even selector 6's preloaded buffer is chosen by its flag.
fn executable(bytes: []const u8) Error!Source {
    if (bytes.len < 2048 or !std.mem.eql(u8, bytes[0..8], "PS-X EXE")) return error.InvalidDuelSource;
    const exe = Source{ .bytes = bytes[2048..], .base = std.mem.readInt(u32, bytes[24..28], .little) };
    if (!try exe.is(try exe.offset(0x80090300, 16), &.{ 0x80431275, 0x24020006, 0x10620015, 0x00031880 }) or
        !try exe.is(try exe.offset(0x80090354, 12), &.{ 0x3c058015, 0x0c01e99f, 0x34a5dc50 }) or
        !try exe.is(try exe.offset(0x800903d8, 32), &.{ 0x3c02800f, 0x8c42cb6c, 0, 0x14400003, 0x3484dc50, 0x3c048010, 0x3484dc50, 0x8c820000 }) or
        !try exe.is(try exe.offset(0x800d4c50, 12), &.{ 0x00021402, 0x03e00008, 0x30427fff })) return error.UnboundDuelProgram;
    return exe;
}
fn programBaseAt(exe: Source, flags_ram: u32, selector: u8) Error!u32 {
    if (selector >= 7) return error.UnboundDuelProgram;
    return if (try exe.word(try exe.offset(flags_ram + 4 * @as(u32, selector), 4)) != 0) 0x8015dc50 else 0x8010dc50;
}
fn programBase(exe: Source, selector: u8) Error!u32 {
    return programBaseAt(exe, 0x800ecb54, selector);
}
fn dataEntry(entries: []const catalog.CatalogEntry, size: u32, lba: u32) Error!catalog.CatalogEntry {
    var hit: ?catalog.CatalogEntry = null;
    for (entries) |e| {
        if (e.dir or e.size != size or e.lba != lba or !std.mem.startsWith(u8, e.path, "CDROM/260_IKKI/IDAT_")) continue;
        if (hit != null) return error.InvalidDuelMaterial;
        hit = e;
    }
    return hit orelse error.InvalidDuelMaterial;
}
fn trampoline(s: Source, entry: usize) Error!usize {
    if (!try s.is(entry + 8, &.{ 0x3c018006, 0xac222268, 0x03e00008, 0x00001021 })) return error.UnboundDuelProgram;
    return s.offset(try s.address(entry, entry + 4, 0x3c02, 0x2442), 24);
}
fn loadWithMode(s: Source, route: routes.Route, entries: []const catalog.CatalogEntry, regional: bool) Error!Load {
    if (route.selector >= 7 or route.previously_loaded != (route.selector == 6)) return error.UnboundDuelProgram;
    const e = try s.ptr(0, 0x80);
    if (route.previously_loaded) {
        const init = try trampoline(s, try trampoline(s, e));
        if (!try s.is(init + 0x58, &.{0x24055460}) or !try s.is(init + 0x74, &.{ 0xac620318, 0x0200f809 })) return error.UnboundDuelProgram;
        return .{ .embedded = try s.offset(try s.address(init + 0x68, init + 0x6c, 0x3c02, 0x2442), 0x38) };
    }
    const normal = if (regional)
        (try s.word(e + 4) == 0x3c028007 and (try s.word(e + 8)) >> 16 == 0x3442)
    else
        try s.is(e + 4, &.{ 0x3c028007, 0x3442a67c });
    const table_addr = if (normal) addr: {
        if (!try s.is(e + 0x10, &.{ 0x3c108006, 0x36101000, 0x3c058002, 0x34a5b000 }) or
            try s.word(e + 0x28) != 0x82031275 or !try s.is(e + 0x30, &.{ 0x00031880, 0x00641821, 0x8c640000 }) or try s.word(e + 0x40) != 0x0040f809) return error.UnboundDuelProgram;
        break :addr try s.address(e + 0x20, e + 0x2c, 0x3c04, 0x2484);
    } else addr: {
        const alt_ok = if (regional)
            (try s.word(e + 0x2c) == 0x3c028007 and (try s.word(e + 0x30)) >> 16 == 0x3442 and
                try s.is(e + 0x34, &.{ 0x3c118006, 0x36311000, 0x3c058002 }))
        else
            try s.is(e + 0x2c, &.{ 0x3c028007, 0x3442a67c, 0x3c118006, 0x36311000, 0x3c058002 });
        if (!alt_ok or try s.word(e + 0x44) != 0x82231275 or
            !try s.is(e + 0x4c, &.{ 0x00031880, 0x00641821, 0x8c640000, 0x34a5b000, 0x0040f809 })) return error.UnboundDuelProgram;
        break :addr try s.address(e + 0x40, e + 0x48, 0x3c04, 0x2484);
    };
    const adopt = e + @as(usize, if (normal) 0x120 else 0x140);
    if (!try s.is(adopt, &.{ 0x3c038003, 0x8c63b000 }) or try s.word(adopt + 0x18) != 0xac430318) return error.UnboundDuelProgram;
    const tab = try s.offset(table_addr, 7 * 4);
    const d = try s.ptr(tab + 4 * @as(usize, route.selector), 8);
    return .{ .disk = try dataEntry(entries, try s.word(d), try s.word(d + 4)) };
}
fn load(s: Source, route: routes.Route, entries: []const catalog.CatalogEntry) Error!Load {
    return loadWithMode(s, route, entries, false);
}

/// The original opens context 0, then indexes a native 3x3 table by the
/// confirmed player choice (state+20) and AI result (+1c). It writes the
/// next dialogue context to +10, not a victory flag. The same complete
/// load/index/store sequence must occur exactly once in the program.
const Matchup = wire.Matchup;
fn matchup(s: Source) Error!Matchup {
    const entry = try s.ptr(0, 4);
    var hit: ?Matchup = null;
    var p = entry + 24;
    while (p + 48 <= s.bytes.len) : (p += 4) {
        if (try s.word(p) != 0x8ca30020 or !try s.is(p + 8, &.{
            0x00031040, 0x00431021, 0x00021080, 0x8ca3001c, 0x00441021,
            0x00031880, 0x00621821, 0x8c620000, 0x24b1061c, 0xaca20010,
        })) continue;
        const table_addr = try s.address(p - 24, p + 4, 0x3c04, 0x2484);
        const table = try s.offset(table_addr, 36);
        if (hit != null or table <= p + 44) return error.UnboundDuelProgram;
        var rows: [3][3]u8 = undefined;
        for (&rows, 0..) |*row, i| for (row, 0..) |*cell, j| {
            const ctx = try s.word(table + 4 * (3 * i + j));
            if (ctx >= 10) return error.InvalidDuelChoices;
            cell.* = @intCast(ctx);
        };
        hit = .{ .consumer = p, .table = table, .contexts = rows };
    }
    return hit orelse error.UnboundDuelProgram;
}

// Original round-end predicate, before per-duel teardown / field return.
// The source checks the controlled fighter's KO first, then the opponent's.
// Additional early endings are not interchangeable across the seven IPRGs.
pub const Ending = wire.Ending;
fn ending(s: Source) Error!Ending {
    var hit: ?Ending = null;
    var p = (try s.ptr(0, 4)) + 0x40;
    while (p + 0x164 <= s.bytes.len) : (p += 4) {
        if (try s.word(p) != 0xa08003a5 or (try s.word(p - 4)) >> 26 != 2 or !try s.is(p - 44, &.{ 0, 0x1040000a, 0x24020040 })) continue;
        // state+61C points at two live fighter rows with stride E0. Both
        // branches read the very same KO (+CE) byte from their own fighter.
        const fighter_base = try s.word(p - 52);
        if (fighter_base >> 26 != 9 or fighter_base & 0xffff != 0x061c) continue;
        const reg = (fighter_base >> 16) & 31;
        if (try s.word(p - 48) != 0x900200ce | (reg << 21) or try s.word(p + 4) != 0x900201ae | (reg << 21) or try s.word(p + 8) != 0) continue;
        const loss = try s.word(p - 20);
        if (loss != 0xa06003a4) continue;
        const branch = try s.word(p + 12);
        const short = branch == 0x1040000d;
        if (!short and branch != 0x1040000e) continue;
        if (try s.word(p + @as(usize, if (short) 28 else 16)) != 0x24050001 or try s.word(p + 32) != 0xa08503a4 or
            try s.word(p + @as(usize, if (short) 48 else 52)) != 0xa06503a5) continue;
        const c = p + @as(usize, if (short) 68 else 72);
        var rule: Ending = undefined;
        rule.ko_dispatch = p;
        if (try s.word(c + 4) == 0x8c830338 and try s.is(c + 12, &.{ 0xac8211b8, 0x24630001, 0xac830338, 0x03e00008, 0x24020001 })) {
            rule.extra = .none;
        } else if (try s.is(c, &.{ 0x8c820338, 0, 0x24420001, 0xac820338, 0x84620186, 0x84630184, 0, 0x00431023 }) and
            try s.word(c + 32) >> 16 == 0x2842 and try s.word(c + 36) == 0x1440000f and
            try s.is(c + 44, &.{ 0x24020001, 0xa0800329 }) and try s.word(c + 56) == 0x00403021 and try s.word(c + 80) == 0xa08603a5)
        {
            const d = try s.half(c + 32);
            if (d == 0 or d > 0x7fff) return error.UnboundDuelProgram;
            rule.extra = .{ .dealt_damage_at_least = d };
        } else if (try s.is(c, &.{ 0x8ca20338, 0x3c046666, 0x24420001, 0xaca20338, 0x84c200a6, 0x34846667, 0x00021840, 0x00621821, 0x00640018, 0x00031fc3, 0x84c200a4, 0x00004010, 0x00082083, 0x00832023, 0x0044102a, 0x1040000e, 0x24020001 }) and
            try s.word(c + 100) == 0xa08003a5)
        {
            // (3*maximum)/10, strictly less; not a percentage rounded up.
            rule.extra = .{ .hero_below_tenths = 3 };
        } else if (try s.is(c, &.{ 0x8c830020, 0x24020001, 0x10620002, 0x3c10800d, 0xa4800342 }) and
            try s.is(p + 0x84, &.{ 0x8c820338, 0x24030003, 0x24420001, 0x14430015, 0xac820338, 0x84820342, 0, 0x10400011 }) and
            try s.word(p + 0xd8) == 0xa08003a5 and
            try s.is(p + 0xe8, &.{ 0x3c026666, 0x864300a6, 0x34426667, 0x00031880, 0x00620018, 0x00031fc3, 0x864200a4, 0x00003810, 0x00072083, 0x00832023, 0x0044102a, 0x10400017 }) and try s.word(p + 0x160) == 0xa0a003a5)
        {
            rule.extra = .{ .hero_below_tenths_or_marked_defend = .{ .tenths = 4, .completed_round = 3 } };
        } else return error.UnboundDuelProgram;
        if (hit != null) return error.UnboundDuelProgram;
        hit = rule;
    }
    return hit orelse error.UnboundDuelProgram;
}

pub const Command = wire.Command;
pub const Policy = wire.Policy;
fn cutoff(s: Source, p: usize, op: u16) Error!u8 {
    const w = try s.word(p);
    if (w >> 16 != op or (w & 0xffff) > 100) return error.UnboundDuelProgram;
    return @intCast(w & 0xffff);
}
fn policy(s: Source, start: usize) Error!?Policy {
    // These callback contracts compare the complete RNG, scaling, branch
    // delay slots and returned command. A similar-looking callback is held.
    if (try s.word(start) != 0x27bdffe8) return null;
    const initial_mark = try s.word(start + 4) == 0xafbf0010;
    if (initial_mark and !try s.is(start + 4, &.{ 0xafbf0010, 0x8c820338, 0, 0x14400004, 0x3c02800d, 0x24020001, 0xa4820342 })) return null;
    const rng = start + @as(usize, if (initial_mark) 0x20 else 4);
    if (!try s.is(rng, &.{ 0x3c02800d, 0x34424c2c })) return null;
    const invoke = rng + @as(usize, if (initial_mark) 12 else 16);
    if ((!initial_mark and try s.word(rng + 12) != 0xafbf0010) or try s.word(invoke) != 0x0040f809) return null;
    const spill = s.address(rng + 8, invoke + 4, 0x3c03, 0xac62) catch return null;
    _ = s.offset(spill, 4) catch return null;
    const scale = invoke + 8;
    if (!try s.is(scale, &.{ 0x00021840, 0x00621821, 0x000318c0, 0x00621821, 0x00031080 })) return null;
    const tail = scale + 20;
    if (try s.is(tail, &.{ 0x04410003, 0x00021bc3, 0x24427fff, 0x00021bc3 })) {
        if (initial_mark or !try s.is(tail + 20, &.{ 0x14400005, 0x00002021 }) or
            !try s.is(tail + 32, &.{ 0x10400002, 0x24040002, 0x24040001, 0x8fbf0010, 0x00801021, 0x03e00008, 0x27bd0018 })) return null;
        const a = cutoff(s, tail + 16, 0x2862) catch return null;
        const b = cutoff(s, tail + 28, 0x2862) catch return null;
        if (a > b) return null;
        return .{ .kind = .weighted_three, .attack_below = a, .defend_below = b };
    }
    if (!try s.is(tail, &.{ 0x04410002, 0, 0x24427fff, 0x000213c3 }) or
        !try s.is(tail + 20, &.{ 0x8fbf0010, 0x38420001, 0x03e00008, 0x27bd0018 })) return null;
    return .{ .kind = if (initial_mark) .weighted_two_with_initial_mark else .weighted_two, .attack_below = cutoff(s, tail + 16, 0x2842) catch return null, .defend_below = 100 };
}

const Caption = wire.Caption;
const Choices = wire.Choices;
const Fighter = wire.Fighter;
fn caption(s: Source, p: usize, end: usize) Error!Caption {
    if (p >= end or end > s.bytes.len or p & 3 != 0) return error.InvalidDuelChoices;
    var i = p;
    while (i < end) {
        switch (s.bytes[i]) {
            0 => return if (i > p) .{ .offset = p, .bytes = i - p } else error.InvalidDuelChoices,
            5, 7 => i += 2,
            else => i += 1,
        }
    }
    return error.InvalidDuelChoices;
}
fn fighterWithCheck(arena: std.mem.Allocator, s: Source, h: usize, player: bool, check_english_labels: bool) !Fighter {
    _ = try s.span(h, 0x40);
    const table = try s.ptr(h + 0x30, 10 * 4);
    const vector_count: usize = if (player) 1 else 10;
    if (table < vector_count * 12 or table - vector_count * 12 < h + 0x40) return error.InvalidDuelChoices;
    const vectors = table - vector_count * 12;
    var res = Fighter{ .offset = h, .native_id = s.bytes[h], .initial_hp = try s.half(h + 4), .maximum_hp = try s.half(h + 8), .native_stats = undefined, .contexts = undefined };
    for (&res.native_stats, 0..) |*v, i| v.* = try s.half(h + 0x20 + 2 * i);
    const labels = [_][]const u8{ "Attack", "Defend", "Wild Attack" };
    var next_line: ?usize = null;
    for (&res.contexts, 0..) |*row, i| {
        const group = try s.ptr(table + 4 * i, 12);
        if (group != vectors + (if (player) @as(usize, 0) else i) * 12) return error.InvalidDuelChoices;
        for (row, 0..) |*line, j| {
            const p = try s.ptr(group + 4 * j, 1);
            if (p < h + 0x40) return error.InvalidDuelChoices;
            line.* = try caption(s, p, vectors);
            if (!player or i == 0) {
                if (next_line) |expect| {
                    if (p != expect) return error.InvalidDuelChoices;
                }
                next_line = std.mem.alignForward(usize, p + line.bytes + 1, 4);
                if (next_line.? > vectors or !std.mem.allEqual(u8, s.bytes[p + line.bytes + 1 .. next_line.?], 0)) return error.InvalidDuelChoices;
            }
            if (check_english_labels and player and i == 0) {
                const decoded = try text.decodeAlloc(arena, s.bytes[p..][0..line.bytes], .{ .dialogue_controls = true });
                defer arena.free(decoded);
                if (!std.mem.eql(u8, decoded, labels[j])) return error.InvalidDuelChoices;
            }
        }
    }
    if (next_line != vectors) return error.InvalidDuelChoices;
    return res;
}
fn fighter(arena: std.mem.Allocator, s: Source, h: usize, player: bool) !Fighter {
    return fighterWithCheck(arena, s, h, player, true);
}
const Material = wire.Material;
fn inspectWithCheck(arena: std.mem.Allocator, s: Source, r: usize, check_english_labels: bool) !Material {
    _ = try s.span(r, 0x38);
    const a = try s.ptr(r + 20, 4);
    const p = try s.ptr(r + 8, 0x40);
    const o = try s.ptr(r + 12, 0x40);
    if (p == o or r & 3 != 0) return error.InvalidDuelMaterial;
    return .{ .root_offset = r, .raw_return_flag = try s.word(r), .stage_offset = try s.ptr(r + 4, 4), .player = try fighterWithCheck(arena, s, p, true, check_english_labels), .opponent = try fighterWithCheck(arena, s, o, false, check_english_labels), .opponent_selector_offset = a, .opponent_policy = try policy(s, a) };
}
fn inspect(arena: std.mem.Allocator, s: Source, r: usize) !Material {
    return inspectWithCheck(arena, s, r, true);
}

const release = @import("s2_release.zig").north_america_1_0_profile;
const max_asset = 512 * 1024;

/// All IPRGs come from the executable's physical table. The material source is
/// resolved by the selected IPRG, not its filename: selector 6 enters a resident
/// IPRG which contains the material itself. It never requests a seventh IDAT.
fn compile(io: std.Io, arena: std.mem.Allocator, gpa: std.mem.Allocator, reader: anytype, bytes: []const u8, entries: []const catalog.CatalogEntry) !wire.Packet {
    if (bytes.len != release.boot_size or !std.mem.eql(u8, &catalog.sha256Hex(bytes), release.boot_sha256))
        return error.UnrecognizedDuelSource;
    const exe = try executable(bytes);
    var out = wire.Packet{ .schema = wire.schema, .executable_sha256 = release.boot_sha256, .commands = wire.commands, .programs = undefined, .content_sha256 = wire.retail_content };
    for (try routes.duelPrograms(bytes, entries), 0..) |file, i| {
        if (file.size > max_asset) return error.DuelSourceTooLarge;
        const selector: u8 = @intCast(i);
        const route = routes.Route{ .selector = selector, .program_path = file.path, .previously_loaded = selector == 6 };
        const program = try reader.extract(io, gpa, file.lba, file.size);
        defer gpa.free(program);
        if (program.len != file.size) return error.WrongDuelSourceExtent;
        const code = Source{ .base = try programBase(exe, selector), .bytes = program };
        const owner = try load(code, route, entries);
        const material, const data_file, const data_base, const data_hash = switch (owner) {
            .disk => |d| get: {
                if (d.size > max_asset) return error.DuelSourceTooLarge;
                const raw = try reader.extract(io, gpa, d.lba, d.size);
                defer gpa.free(raw);
                if (raw.len != d.size) return error.WrongDuelSourceExtent;
                const data = Source{ .base = idat_base, .bytes = raw };
                break :get .{
                    try inspect(arena, data, try data.ptr(0, 0x38)),
                    @as(?wire.File, .{ .path = d.path, .lba = d.lba, .bytes = d.size }),
                    @as(u32, idat_base),
                    @as(?[]const u8, try arena.dupe(u8, &catalog.sha256Hex(raw))),
                };
            },
            .embedded => |root| .{ try inspect(arena, code, root), @as(?wire.File, null), code.base, @as(?[]const u8, null) },
        };
        out.programs[i] = .{
            .rules = .{
                .selector = selector,
                .program = .{ .path = file.path, .lba = file.lba, .bytes = file.size },
                .program_base = code.base,
                .previously_loaded = route.previously_loaded,
                .next_context = try matchup(code),
                .round_end = try ending(code),
                .material_owner = if (owner == .disk) .selector_disc_read else .embedded_in_resident_program,
                .data_file = data_file,
                .data_base = data_base,
                .material = material,
            },
            .program_sha256 = try arena.dupe(u8, &catalog.sha256Hex(program)),
            .material_sha256 = data_hash,
        };
    }
    // This independently pinned digest qualifies only the known native rules
    // and physical sources. An unmodeled callback cannot be silently omitted.
    try out.validate(gpa, wire.retail_content);
    return out;
}

/// Publish into the normal shared duel artifact. A selected preview does not
/// advertise a native scenario, acquire any IPRG/IDAT, or borrow an S1 asset.
pub fn writeCampaign(io: std.Io, gpa: std.mem.Allocator, image: anytype, exe: []const u8, entries: []const catalog.CatalogEntry, dir: std.Io.Dir, retail: bool) !?[]const u8 {
    if (!retail) {
        try dir.writeFile(io, .{ .sub_path = "duels.zon", .data = ".{}\n" });
        return null;
    }
    var tmp = std.heap.ArenaAllocator.init(gpa);
    defer tmp.deinit();
    const packet = try compile(io, tmp.allocator(), gpa, image, exe, entries);
    const data = try packet.encode(gpa);
    defer gpa.free(data);
    try dir.writeFile(io, .{ .sub_path = "duels.zon", .data = data });
    return wire.retail_content;
}

pub fn writeCampaignForProfile(
    io: std.Io,
    gpa: std.mem.Allocator,
    out_arena: std.mem.Allocator,
    image: anytype,
    profile: *const @import("s2_release.zig").Profile,
    exe_bytes: []const u8,
    entries: []const catalog.CatalogEntry,
    dir: std.Io.Dir,
    retail: bool,
) !?[]const u8 {
    if (profile.id == .north_america_1_0) {
        return writeCampaign(io, gpa, image, exe_bytes, entries, dir, retail);
    }
    if (!retail) {
        try dir.writeFile(io, .{ .sub_path = "duels.zon", .data = ".{}\n" });
        return null;
    }
    var tmp = std.heap.ArenaAllocator.init(gpa);
    defer tmp.deinit();
    const arena = tmp.allocator();
    if (exe_bytes.len != profile.boot_size or !std.mem.eql(u8, &catalog.sha256Hex(exe_bytes), profile.boot_sha256)) {
        try dir.writeFile(io, .{ .sub_path = "duels.zon", .data = ".{}\n" });
        return null;
    }
    const exe_src = Source{ .bytes = exe_bytes[2048..], .base = std.mem.readInt(u32, exe_bytes[24..28], .little) };
    const duel_table_ram = profile.war_table_ram + 0x3cc;
    const duel_flags_ram = profile.war_table_ram + 0x3e8;
    const files = routes.duelProgramsAt(exe_bytes, duel_table_ram, entries) catch {
        try dir.writeFile(io, .{ .sub_path = "duels.zon", .data = ".{}\n" });
        return null;
    };
    var out = wire.Packet{ .schema = wire.schema, .executable_sha256 = profile.boot_sha256, .commands = wire.commands, .programs = undefined, .content_sha256 = "" };
    for (files, 0..) |file, i| {
        if (file.size > max_asset) {
            try dir.writeFile(io, .{ .sub_path = "duels.zon", .data = ".{}\n" });
            return null;
        }
        const selector: u8 = @intCast(i);
        const route = routes.Route{ .selector = selector, .program_path = file.path, .previously_loaded = selector == 6 };
        const program = try image.extract(io, gpa, file.lba, file.size);
        defer gpa.free(program);
        const code = Source{ .base = programBaseAt(exe_src, duel_flags_ram, selector) catch {
            try dir.writeFile(io, .{ .sub_path = "duels.zon", .data = ".{}\n" });
            return null;
        }, .bytes = program };
        const owner = loadWithMode(code, route, entries, true) catch {
            try dir.writeFile(io, .{ .sub_path = "duels.zon", .data = ".{}\n" });
            return null;
        };
        const material, const data_file, const data_base, const data_hash = switch (owner) {
            .disk => |d| get: {
                if (d.size > max_asset) {
                    try dir.writeFile(io, .{ .sub_path = "duels.zon", .data = ".{}\n" });
                    return null;
                }
                const raw = try image.extract(io, gpa, d.lba, d.size);
                defer gpa.free(raw);
                const data = Source{ .base = idat_base, .bytes = raw };
                const root = data.ptr(0, 0x38) catch {
                    try dir.writeFile(io, .{ .sub_path = "duels.zon", .data = ".{}\n" });
                    return null;
                };
                const mat = inspectWithCheck(arena, data, root, false) catch {
                    try dir.writeFile(io, .{ .sub_path = "duels.zon", .data = ".{}\n" });
                    return null;
                };
                break :get .{
                    mat,
                    @as(?wire.File, .{ .path = d.path, .lba = d.lba, .bytes = d.size }),
                    @as(u32, idat_base),
                    @as(?[]const u8, try arena.dupe(u8, &catalog.sha256Hex(raw))),
                };
            },
            .embedded => |root| blk_emb: {
                const mat = inspectWithCheck(arena, code, root, false) catch {
                    try dir.writeFile(io, .{ .sub_path = "duels.zon", .data = ".{}\n" });
                    return null;
                };
                break :blk_emb .{ mat, @as(?wire.File, null), code.base, @as(?[]const u8, null) };
            },
        };
        out.programs[i] = .{
            .rules = .{
                .selector = selector,
                .program = .{ .path = file.path, .lba = file.lba, .bytes = file.size },
                .program_base = code.base,
                .previously_loaded = route.previously_loaded,
                .next_context = matchup(code) catch {
                    try dir.writeFile(io, .{ .sub_path = "duels.zon", .data = ".{}\n" });
                    return null;
                },
                .round_end = ending(code) catch {
                    try dir.writeFile(io, .{ .sub_path = "duels.zon", .data = ".{}\n" });
                    return null;
                },
                .material_owner = if (owner == .disk) .selector_disc_read else .embedded_in_resident_program,
                .data_file = data_file,
                .data_base = data_base,
                .material = material,
            },
            .program_sha256 = try arena.dupe(u8, &catalog.sha256Hex(program)),
            .material_sha256 = data_hash,
        };
    }
    const content_hex = out.contentHashRegional(gpa) catch {
        try dir.writeFile(io, .{ .sub_path = "duels.zon", .data = ".{}\n" });
        return null;
    };
    const stamp = try out_arena.dupe(u8, &content_hex);
    out.content_sha256 = stamp;
    const data = try out.encodeRegional(gpa);
    defer gpa.free(data);
    try dir.writeFile(io, .{ .sub_path = "duels.zon", .data = data });
    return stamp;
}
test "a size or LBA alone never binds a data program, nor does the similarly named IPRG" {
    const es = [_]catalog.CatalogEntry{
        .{ .path = "CDROM/260_IKKI/IDAT_X.BIN", .size = 20, .lba = 12 },
        .{ .path = "CDROM/260_IKKI/IDAT_Y.BIN", .size = 21, .lba = 11 },
        .{ .path = "CDROM/260_IKKI/IPRG_X.BIN", .size = 20, .lba = 11 },
        .{ .path = "CDROM/260_IKKI/IDAT_Z.BIN", .size = 20, .lba = 11 },
        .{ .path = "CDROM/260_IKKI/IDAT_COPY.BIN", .size = 20, .lba = 11 },
    };
    try std.testing.expectError(error.InvalidDuelMaterial, dataEntry(es[0..3], 20, 11));
    try std.testing.expectEqualStrings(es[3].path, (try dataEntry(es[0..4], 20, 11)).path);
    try std.testing.expectError(error.InvalidDuelMaterial, dataEntry(&es, 20, 11));
}
test "taunt controls take their argument, without treating vector bytes as text" {
    const s: Source = .{ .base = 0x1000, .bytes = &.{ 0x24, 0x05, 0, 0x07, 0x00, 0xa4, 0x00, 0 } };
    try std.testing.expectEqual(Caption{ .offset = 0, .bytes = 6 }, try caption(s, 0, 8));
    try std.testing.expectError(error.InvalidDuelChoices, caption(s, 0, 6));
    try std.testing.expectError(error.InvalidDuelChoices, caption(s, 1, 8));
    try std.testing.expectError(error.InvalidDuelChoices, caption(s, 4, 8));
}

test "retail selector table and IPRG consumer acquire six real IDATs and one embedded bank" {
    const t = std.testing;
    const gpa = t.allocator;
    var arena = std.heap.ArenaAllocator.init(gpa);
    defer arena.deinit();
    const a = arena.allocator();
    const dir_path = t.environ.getAlloc(a, "SUIKODEN_TEST_S2_DUEL_SOURCE_DIR") catch |e| switch (e) {
        error.EnvironmentVariableMissing => return error.SkipZigTest,
        else => return e,
    };
    const exe_path = t.environ.getAlloc(a, "SUIKODEN_TEST_S2_SLUS") catch |e| switch (e) {
        error.EnvironmentVariableMissing => return error.SkipZigTest,
        else => return e,
    };
    var files = try std.Io.Dir.cwd().openDir(t.io, dir_path, .{});
    defer files.close(t.io);
    const exe = try std.Io.Dir.cwd().readFileAlloc(t.io, exe_path, a, .limited(1024 * 1024));
    // Captured ISO records in directory order (not executable selector order).
    const es = [_]catalog.CatalogEntry{
        .{ .path = "CDROM/260_IKKI/IDAT_A3.BIN", .lba = 119646, .size = 159224 },
        .{ .path = "CDROM/260_IKKI/IDAT_A4.BIN", .lba = 119724, .size = 159156 },
        .{ .path = "CDROM/260_IKKI/IDAT_B2.BIN", .lba = 119802, .size = 135084 },
        .{ .path = "CDROM/260_IKKI/IDAT_D.BIN", .lba = 119868, .size = 153592 },
        .{ .path = "CDROM/260_IKKI/IDAT_D2.BIN", .lba = 119943, .size = 154336 },
        .{ .path = "CDROM/260_IKKI/IDAT_D3.BIN", .lba = 120019, .size = 183064 },
        .{ .path = "CDROM/260_IKKI/IDAT_J.BIN", .lba = 120109, .size = 132328 },
        .{ .path = "CDROM/260_IKKI/IPRG_A3.BIN", .lba = 120174, .size = 140240 },
        .{ .path = "CDROM/260_IKKI/IPRG_A4.BIN", .lba = 120243, .size = 271080 },
        .{ .path = "CDROM/260_IKKI/IPRG_B2.BIN", .lba = 120376, .size = 137048 },
        .{ .path = "CDROM/260_IKKI/IPRG_D.BIN", .lba = 120443, .size = 138472 },
        .{ .path = "CDROM/260_IKKI/IPRG_D2.BIN", .lba = 120511, .size = 138512 },
        .{ .path = "CDROM/260_IKKI/IPRG_D3.BIN", .lba = 120579, .size = 139296 },
        .{ .path = "CDROM/260_IKKI/IPRG_J.BIN", .lba = 120648, .size = 138160 },
    };
    const Reader = struct {
        files: std.Io.Dir,
        read: [es.len]bool = @splat(false),
        corrupt: ?u64 = null,

        fn extract(r: *@This(), io: std.Io, alloc: std.mem.Allocator, lba: u64, size: u64) ![]u8 {
            for (es, 0..) |file, i| if (file.lba == lba and file.size == size) {
                if (r.read[i]) return error.DuplicateDuelSourceRead;
                r.read[i] = true;
                const bytes = try r.files.readFileAlloc(io, std.fs.path.basename(file.path), alloc, .limited(max_asset + 1));
                if (r.corrupt == lba) bytes[bytes.len - 1] ^= 1;
                return bytes;
            };
            return error.UnknownDuelSourceRead;
        }
    };
    var r = Reader{ .files = files };
    var tmp = t.tmpDir(.{});
    defer tmp.cleanup();
    try t.expect((try writeCampaign(t.io, gpa, &r, &.{}, &.{}, tmp.dir, false)) == null);
    try t.expectEqual(@as(usize, 0), std.mem.count(bool, &r.read, &.{true}));
    try t.expectError(error.UnrecognizedDuelSource, compile(t.io, a, gpa, &r, exe[0 .. exe.len - 1], &es));
    const pkt = try compile(t.io, a, gpa, &r, exe, &es);
    try t.expectEqual(@as(usize, 13), std.mem.count(bool, &r.read, &.{true}));
    for (es, r.read) |file, acquired| try t.expectEqual(!std.mem.endsWith(u8, file.path, "IDAT_A4.BIN"), acquired);
    try t.expect(pkt.program(7) == null and pkt.program(6).?.rules.data_file == null and pkt.program(6).?.material_sha256 == null);
    const expected = [_]struct { cid: u8, hp: u16, max: u16, attack: u8, defend: u8 }{
        .{ .cid = 2, .hp = 300, .max = 300, .attack = 40, .defend = 85 },
        .{ .cid = 37, .hp = 250, .max = 250, .attack = 30, .defend = 55 },
        .{ .cid = 140, .hp = 135, .max = 500, .attack = 45, .defend = 75 },
        .{ .cid = 149, .hp = 500, .max = 500, .attack = 35, .defend = 70 },
        .{ .cid = 140, .hp = 700, .max = 700, .attack = 60, .defend = 100 },
        .{ .cid = 37, .hp = 350, .max = 350, .attack = 30, .defend = 55 },
        .{ .cid = 140, .hp = 700, .max = 700, .attack = 70, .defend = 100 },
    };
    for (pkt.programs, expected) |entry, want| {
        const m = entry.rules.material;
        try t.expectEqual(want.cid, m.opponent.native_id);
        try t.expectEqual(want.hp, m.opponent.initial_hp);
        try t.expectEqual(want.max, m.opponent.maximum_hp);
        try t.expectEqual(want.attack, m.opponent_policy.?.attack_below);
        try t.expectEqual(want.defend, m.opponent_policy.?.defend_below);
    }
    var changed = pkt;
    changed.programs[4].rules.material.opponent.initial_hp = 699;
    try t.expectError(error.DuelPackageMismatch, changed.validate(gpa, wire.retail_content));
    changed = pkt;
    changed.programs[6].rules.data_file = pkt.programs[4].rules.data_file;
    try t.expectError(error.WrongDuelMaterialOwner, changed.validate(gpa, wire.retail_content));
    // Same name, extent, parseable decisions: an altered physical program
    // cannot acquire the original fingerprint, even outside inspected labels.
    r = .{ .files = files, .corrupt = 120443 };
    try t.expectError(error.UnrecognizedDuelSource, compile(t.io, a, gpa, &r, exe, &es));
}
