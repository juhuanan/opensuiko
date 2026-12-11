//! Native shops, inns and disc-wide field service parameter compiler (C8).
//!
//! Service instructions in area files supply shop stock, blacksmith limits
//! and service callers. The selected release supplies its text, item names,
//! inn rules and appraisal fee.
const std = @import("std");
const catalog = @import("catalog.zig");
const content = @import("services_content");
const inn = @import("inn.zig");
const inn_content = @import("inn_content");
const ps1 = @import("ps1_release.zig");
const japanese_text = @import("japanese_text.zig");
const items = @import("items.zig");
const ps1_reader = @import("ps1_reader.zig");
const sort = @import("sort.zig");
const text = @import("text.zig");
const zon = @import("zon_fmt.zig");

const overlay_base: u32 = 0x80010000;
const room_record_size: usize = 16;
const entity_stride: usize = 24;
const max_map_dim: usize = 256;
const vb6_path = inn.disc_path;

pub const Output = struct {
    service_catalog: content.ServiceCatalog,
    inn_rules: inn_content.Rules,
    inn_layout: inn.Layout,
    vb6_entry: catalog.CatalogEntry,
    vb6_sha256: [64]u8,
};

fn pointerAt(data: []const u8, offset: usize) ?usize {
    return ps1_reader.tryPointer(data, offset, overlay_base);
}

fn pointerFromAddr(data: []const u8, va: u32) ?usize {
    return ps1_reader.toOffset(overlay_base, va, data.len) catch null;
}

fn fixedOperand(op: u8) ?u32 {
    return switch (op) {
        0 => 5,
        1 => 1,
        2 => 0,
        5 => 3,
        8 => 2,
        9 => 2,
        10 => 1,
        11 => 1,
        12 => 0,
        14 => 0,
        16 => 2,
        17 => 2,
        18 => 2,
        19 => 0,
        20 => 1,
        22 => 2,
        23 => 1,
        24 => 0,
        25 => 0,
        26 => 1,
        27 => 1,
        28 => 3,
        29 => 1,
        30 => 0,
        33 => 2,
        35 => 1,
        36 => 0,
        37 => 0,
        38 => 2,
        41 => 2,
        42 => 0,
        43 => 0,
        44 => 0,
        45 => 1,
        46 => 1,
        48 => 0,
        49 => 0,
        51 => 0,
        53 => 1,
        54 => 0,
        55 => 0,
        56 => 0,
        57 => 0,
        58 => 1,
        60 => 1,
        61 => 1,
        62 => 1,
        63 => 2,
        0x41 => 1,
        0x42 => 1,
        0x43 => 2,
        0x44 => 1,
        0x46 => 0,
        0x48 => 1,
        0x4A => 2,
        0x4E => 1,
        0x51 => 2,
        else => null,
    };
}

fn condLayout(op: u8, data: []const u8, pc: usize) ?u32 {
    const prefix: usize = switch (op) {
        0x04, 0x07 => 2,
        else => 1,
    };
    var width = prefix;
    if (op == 0x4C and pc + 2 < data.len and data[pc + 1] == 0) width = 2;
    if (pc + 1 + width > data.len) return null;
    const b = data[pc + 1 ..][0..width];
    return switch (op) {
        0x04 => if (b[1] == 0xFF) 3 else 2,
        0x06 => 1 + 3 * @as(u32, b[0]),
        0x07 => if (b[1] == 4) 5 else if (b[1] < 4) @as(u32, 3) else 2,
        0x0D, 0x3B => 1 + @as(u32, b[0]),
        0x0F, 0x1F, 0x45, 0x47 => if (b[0] == 0xFF) @as(u32, 2) else 1,
        0x15 => @max(1, @as(u32, b[0])),
        0x20 => if (b[0] == 0xFC or b[0] == 0xFE) @as(u32, 2) else 1,
        0x22 => if (b[0] == 2) @as(u32, 2) else 1,
        0x2F => if (b[0] & 0x3F == 0) null else @as(u32, b[0] & 0x3F),
        0x34 => if (b[0] == 0xFF) @as(u32, 1) else 1 + 4 * @as(u32, b[0]),
        0x40 => if (b[0] == 0xFE) @as(u32, 4) else if (b[0] == 0xFD) @as(u32, 2) else 1,
        0x49 => if (b[0] == 0xFD) @as(u32, 2) else 1,
        0x4B => if (b[0] <= 2) @as(u32, 3) else 2,
        0x4C => if (b[0] == 0)
            (if (b[1] == 0) @as(u32, 3) else 2)
        else if (b[0] == 1 or b[0] == 2)
            @as(u32, 2)
        else if (b[0] == 3)
            @as(u32, 4)
        else
            1,
        0x4D => if (b[0] == 3) @as(u32, 3) else 2,
        0x4F => if (b[0] == 1) @as(u32, 1) else 3,
        0x50 => if (b[0] <= 2) @as(u32, 2) else 1,
        else => null,
    };
}

fn resolveOpCount(data: []const u8, pc: usize) ?u32 {
    const op = data[pc];
    if (op == 0x32) {
        var p: usize = pc + 2;
        while (p < data.len) : (p += 2) {
            if (data[p] == 5) return @intCast(p - pc);
        }
        return null;
    }
    return condLayout(op, data, pc) orelse fixedOperand(op);
}

const ServiceOp = struct {
    selector: u8,
    arg_index: u8,
};

fn scanServiceOps(allocator: std.mem.Allocator, data: []const u8, start: usize, max_insns: usize) ![]ServiceOp {
    var out: std.ArrayList(ServiceOp) = .empty;
    var pc = start;
    var n: usize = 0;
    while (pc < data.len and n < max_insns) {
        const op = data[pc];
        n += 1;
        if (op == 0x03) {
            if (pc + 1 >= data.len) break;
            const fmt = data[pc + 1];
            const ln: usize = switch (fmt) {
                0xFF => 1,
                0xFE => 3,
                0xFD, 0xFC => 5,
                0xFB => 4,
                0xFA => 6,
                else => 3,
            };
            if (pc + 1 + ln > data.len) break;
            pc += 1 + ln;
            continue;
        }
        if (op == 0xFD or op == 0xF0 or (op >= 0xF8 and op <= 0xFC) or op >= 0xFE or op == 39 or op == 40) {
            pc += 1;
            continue;
        }
        const k = resolveOpCount(data, pc) orelse break;
        if (op == 0x43 and k >= 2 and pc + 2 < data.len) {
            try out.append(allocator, .{ .selector = data[pc + 1], .arg_index = data[pc + 2] });
        }
        if (pc + 1 + k > data.len) break;
        pc += 1 + k;
    }
    return out.toOwnedSlice(allocator);
}

fn readGreeting(allocator: std.mem.Allocator, data: []const u8, off: usize, language: inn.Text) !?[]const u8 {
    if (off >= data.len) return null;
    if (language == .japanese) {
        const label = try japanese_text.decode(allocator, data[off..][0..@min(512, data.len - off)], .little_endian_u16);
        if (label.len > 0) return label;
        allocator.free(label);
        return null;
    }
    var end = off;
    while (end < data.len and end - off < 256 and data[end] != 0x06 and data[end] != 0x00) {
        end += 1;
    }
    if (end == off or end >= data.len) return null;
    const decoded = try text.decodeText(allocator, data[0 .. end + 1], off);
    if (decoded.len == 0) {
        allocator.free(decoded);
        return null;
    }
    return decoded;
}

fn serviceContextPointer(data: []const u8, arg_index: u8) ?usize {
    const root = pointerAt(data, 0) orelse return null;
    const arguments = pointerAt(data, root + 16) orelse return null;
    return pointerAt(data, arguments + 12 + 4 * @as(usize, arg_index));
}

pub fn compile(
    io: std.Io,
    allocator: std.mem.Allocator,
    image: anytype,
    entries: []const catalog.CatalogEntry,
    exe: ps1.Executables,
) !Output {
    const language = inn.textForRelease(exe.profile.id);
    const vb6 = try ps1.readPinned(io, allocator, image, entries, vb6_path, ps1.vb6Pin(exe.profile.id), exe.profile.id);
    const vb6_bytes = vb6.data;
    defer allocator.free(vb6_bytes);
    const inn_layout = try inn.inspect(vb6_bytes);
    const inn_rules = try inn.rulesForText(allocator, vb6_bytes, inn_layout, language);
    const vb6_sha = catalog.sha256Hex(vb6_bytes);

    var item_names: [@import("item_tables_content").item_count][]const u8 = undefined;
    for (&item_names, 1..) |*name, id| name.* = (try items.namedItemForRelease(allocator, exe, @intCast(id))).name;

    // Export services in disc path order.
    var area_entries: std.ArrayList(catalog.CatalogEntry) = .empty;
    for (entries) |entry| {
        if (entry.dir or entry.size == 0) continue;
        if (!std.mem.startsWith(u8, entry.path, "DATA/")) continue;
        if (std.mem.indexOf(u8, entry.path, "_AREA.") == null) continue;
        if (!std.mem.endsWith(u8, entry.path, ".BIN")) continue;
        try area_entries.append(allocator, entry);
    }
    const sorted_areas = try area_entries.toOwnedSlice(allocator);
    sort.byField(catalog.CatalogEntry, "path", sorted_areas);

    var shops: std.ArrayList(content.AreaShop) = .empty;
    var blacksmiths: std.ArrayList(content.AreaBlacksmith) = .empty;
    var inns: std.ArrayList(content.AreaInn) = .empty;
    var other_callers: std.ArrayList(content.AreaServiceCaller) = .empty;

    // Seed verified VB6 room 7 inn alongside disc overlay discovery.
    try inns.append(allocator, .{
        .area_file = vb6_path,
        .room = 7,
        .entity = 0,
        .arg_index = 0,
        .price_per_member = inn_rules.price_per_member,
        .insufficient_funds = inn_rules.insufficient_funds,
    });

    const SeenKey = struct {
        area_idx: usize,
        room: u8,
        entity: u8,
        selector: u8,
        arg_index: u8,
    };
    var seen_callers = std.AutoHashMap(SeenKey, void).init(allocator);
    defer seen_callers.deinit();

    for (sorted_areas, 0..) |area_entry, area_idx| {
        const data = try image.extract(io, allocator, area_entry.lba, area_entry.size);
        const root = pointerAt(data, 0) orelse continue;
        const section_table = pointerAt(data, root + 4) orelse continue;
        const table_off = pointerAt(data, root + 8) orelse continue;

        var invalid_streak: usize = 0;
        var rn: usize = 0;
        while (rn < 48 and table_off + rn * room_record_size + room_record_size <= data.len) : (rn += 1) {
            const off = table_off + rn * room_record_size;
            const section = data[off + 5];
            const sec_off = pointerAt(data, section_table + 4 * @as(usize, section)) orelse {
                invalid_streak += 1;
                if (invalid_streak >= 6) break;
                continue;
            };
            if (sec_off + 0x28 > data.len) {
                invalid_streak += 1;
                if (invalid_streak >= 6) break;
                continue;
            }
            const width = std.mem.readInt(u16, data[sec_off..][0..2], .little);
            const height = std.mem.readInt(u16, data[sec_off + 2 ..][0..2], .little);
            if (width == 0 or width > max_map_dim or height == 0 or height > max_map_dim) {
                invalid_streak += 1;
                if (invalid_streak >= 6) break;
                continue;
            }
            const ent_count = data[off + 4];
            const ent_off = pointerAt(data, off) orelse {
                if (ent_count != 0) {
                    invalid_streak += 1;
                    if (invalid_streak >= 6) break;
                }
                continue;
            };
            invalid_streak = 0;

            for (0..ent_count) |ent_idx| {
                const eo = ent_off + ent_idx * entity_stride;
                if (eo + entity_stride > data.len) break;
                const stream_va = std.mem.readInt(u32, data[eo + 0x0C + 8 ..][0..4], .little);
                const start_off = pointerFromAddr(data, stream_va) orelse continue;
                const ops = try scanServiceOps(allocator, data, start_off, 256);
                for (ops) |svc_op| {
                    const skey = SeenKey{
                        .area_idx = area_idx,
                        .room = @intCast(rn),
                        .entity = @intCast(ent_idx),
                        .selector = svc_op.selector,
                        .arg_index = svc_op.arg_index,
                    };
                    if ((try seen_callers.getOrPut(skey)).found_existing) continue;

                    switch (svc_op.selector) {
                        2 => {
                            const ctx_off = serviceContextPointer(data, svc_op.arg_index) orelse continue;
                            const stock_off = pointerAt(data, ctx_off) orelse continue;
                            var stock_ids: std.ArrayList(u8) = .empty;
                            var stock_names: std.ArrayList([]const u8) = .empty;
                            var cur = stock_off;
                            var valid_stock = true;
                            while (cur < data.len and stock_ids.items.len < 64 and data[cur] != 0) : (cur += 1) {
                                const sid = data[cur];
                                if (sid > item_names.len) {
                                    valid_stock = false;
                                    break;
                                }
                                try stock_ids.append(allocator, sid);
                                try stock_names.append(allocator, item_names[sid - 1]);
                            }
                            if (!valid_stock or cur >= data.len or data[cur] != 0 or stock_ids.items.len == 0) continue;
                            const greeting = if (pointerAt(data, ctx_off + 4)) |goff|
                                try readGreeting(allocator, data, goff, language)
                            else
                                null;
                            try shops.append(allocator, .{
                                .area_file = area_entry.path,
                                .room = @intCast(rn),
                                .entity = @intCast(ent_idx),
                                .arg_index = svc_op.arg_index,
                                .stock_source_ids = try stock_ids.toOwnedSlice(allocator),
                                .stock_names = try stock_names.toOwnedSlice(allocator),
                                .greeting = greeting,
                            });
                        },
                        3 => {
                            const ctx_off = serviceContextPointer(data, svc_op.arg_index) orelse continue;
                            const lim_off = pointerAt(data, ctx_off) orelse continue;
                            if (lim_off >= data.len) continue;
                            const limit = data[lim_off];
                            if (limit == 0 or limit > 16) continue;
                            const greeting = if (pointerAt(data, ctx_off + 4)) |goff|
                                try readGreeting(allocator, data, goff, language)
                            else
                                null;
                            try blacksmiths.append(allocator, .{
                                .area_file = area_entry.path,
                                .room = @intCast(rn),
                                .entity = @intCast(ent_idx),
                                .arg_index = svc_op.arg_index,
                                .level_limit = limit,
                                .greeting = greeting,
                            });
                        },
                        4 => {
                            try other_callers.append(allocator, .{
                                .area_file = area_entry.path,
                                .room = @intCast(rn),
                                .entity = @intCast(ent_idx),
                                .kind = .rune_master,
                                .selector = svc_op.selector,
                                .arg_index = svc_op.arg_index,
                            });
                        },
                        5 => {
                            try other_callers.append(allocator, .{
                                .area_file = area_entry.path,
                                .room = @intCast(rn),
                                .entity = @intCast(ent_idx),
                                .kind = .appraisal,
                                .selector = svc_op.selector,
                                .arg_index = svc_op.arg_index,
                            });
                        },
                        else => {},
                    }
                }
            }
        }
    }

    const svc = content.ServiceCatalog{
        .appraisal_fee = (try items.readAppraisalFee(exe.main.body, exe.profile.id)).fee,
        .shops = try shops.toOwnedSlice(allocator),
        .blacksmiths = try blacksmiths.toOwnedSlice(allocator),
        .inns = try inns.toOwnedSlice(allocator),
        .other_callers = try other_callers.toOwnedSlice(allocator),
    };
    try svc.validate();

    return .{
        .service_catalog = svc,
        .inn_rules = inn_rules,
        .inn_layout = inn_layout,
        .vb6_entry = vb6.entry,
        .vb6_sha256 = vb6_sha,
    };
}

pub fn emitInnZon(allocator: std.mem.Allocator, rules: inn_content.Rules) ![]const u8 {
    return zon.stringifyAlloc(allocator, rules);
}

pub fn emitInnProvenanceZon(allocator: std.mem.Allocator, out_data: Output) ![]const u8 {
    return zon.stringifyAlloc(allocator, .{
        .schema = "suikoden-inn-provenance/1",
        .source = .{
            .file = out_data.vb6_entry.path,
            .lba = out_data.vb6_entry.lba,
            .size = out_data.vb6_entry.size,
            .sha256 = try allocator.dupe(u8, &out_data.vb6_sha256),
        },
        .exporter = "native zig inn compiler",
        .script_offset = out_data.inn_layout.script_offset,
        .context_offset = out_data.inn_layout.context_offset,
        .rate_offset = out_data.inn_layout.rate_offset,
        .rate_factors = .{ out_data.inn_layout.rate, out_data.inn_layout.multiplier },
        .choices_offset = out_data.inn_layout.choices_offset,
        .insufficient_funds_offset = out_data.inn_layout.insufficient_funds_offset,
        .consumers = .{ "0x801397D0", "0x800D9DEC", "0x800D9F2C", "0x800CA60C" },
        .port_choices = .{
            "Save choice deferred to the save/load milestone",
            "60 ticks at 60Hz for the rest fade; charge and heal on confirmation",
            "authored demo start: one injured Hero and 350 bits; no story-state claim",
        },
    });
}

pub fn emitServicesCatalogZon(allocator: std.mem.Allocator, svc: content.ServiceCatalog) ![]const u8 {
    return zon.stringifyAlloc(allocator, svc);
}

test "Japanese service greeting reads complete halfwords" {
    const a = std.testing.allocator;
    const bytes = [_]u8{ 0x47, 0, 0x6e, 0, 0, 0 };
    const greeting = (try readGreeting(a, &bytes, 0, .japanese)).?;
    defer a.free(greeting);
    try std.testing.expectEqualStrings("いら", greeting);
    try std.testing.expectError(error.TruncatedJapaneseGlyph, readGreeting(a, bytes[0..5], 0, .japanese));
}

test "emitInnZon formats suikoden-inn/1 cleanly" {
    const allocator = std.testing.allocator;
    const rules = inn_content.Rules{
        .schema = inn_content.Rules.schema_id,
        .room = "vb6_inn",
        .npc = "innkeeper",
        .price_per_member = 100,
        .choices = .{ "Stay", "Don't stay" },
        .insufficient_funds = "That's not enough \nmoney.",
    };
    const output = try emitInnZon(allocator, rules);
    defer allocator.free(output);
    const parsed = try zon.parseFromSlice(inn_content.Rules, allocator, output, .{});
    defer parsed.deinit();
    try std.testing.expectEqual(@as(u16, 100), parsed.value.price_per_member);
    try std.testing.expectEqualStrings("vb6_inn", parsed.value.room);
}
