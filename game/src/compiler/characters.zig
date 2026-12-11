//! Native character template extractor (C1): ports `kit/tools/character_table.py`.
//!
//! Follows the boot executable's state-copy pointer to 78 x 0x50 new-game records.
//! Sprite IDs come from DATA/04_PLAY files and portraits join by name to MAIN's list.
const std = @import("std");
const catalog = @import("catalog.zig");
const content = @import("character_content");
const zon = @import("zon_fmt.zig");
const text = @import("text.zig");
const seed = @import("new_game_seed.zig");

const ps1 = @import("ps1_release.zig");
const PartyLayout = ps1.PartyLayout;
pub const record_stride: usize = 0x50;
pub const record_count: usize = 78;

const main_char_names_lo: u32 = 0x80170104;
const main_char_names_hi: u32 = 0x80170780;

pub const ProvenanceRecord = struct {
    row: u8,
    off: usize,
    addr: u32,
};

pub const Output = struct {
    templates: content.RosterTemplates,
    provenance: []const ProvenanceRecord,
    slus_lba: u64,
    slus_size: u64,
    slus_sha256: [64]u8,
};

pub fn compile(
    io: std.Io,
    allocator: std.mem.Allocator,
    image: anytype,
    entries: []const catalog.CatalogEntry,
    play_resources: []const catalog.PlayResource,
) !Output {
    const slus = try catalog.loadSlus(io, allocator, image, entries);
    const main_body = (try catalog.loadMain(io, allocator, image, entries)).body;
    return compileFromImages(allocator, slus, main_body, play_resources);
}

pub fn compileFromImages(
    allocator: std.mem.Allocator,
    slus: catalog.ExeImage,
    main_body: []const u8,
    play_resources: []const catalog.PlayResource,
) !Output {
    return compileForLayout(allocator, slus, main_body, play_resources, .reference);
}

pub fn compileForLayout(
    allocator: std.mem.Allocator,
    slus: catalog.ExeImage,
    main_body: []const u8,
    play_resources: []const catalog.PlayResource,
    layout: PartyLayout,
) !Output {
    const names = try characterNamesForLayout(allocator, main_body, layout);
    return compileRoster(allocator, slus, play_resources, .{ .names = names });
}

const Portraits = union(enum) { names: []const []const u8, character_ids: []const u8 };

pub fn compileForRelease(allocator: std.mem.Allocator, exe: ps1.Executables, resources: []const catalog.PlayResource) !Output {
    if (!exe.profile.id.isJapanese())
        return compileForLayout(allocator, exe.boot, exe.main.body, resources, try PartyLayout.forRelease(exe.profile.id));
    // The Japanese name consumer walks the ID list starting at entry 1.
    // The preceding entry is the hero. The first 108 entries have FACE cells.
    const body = exe.main.body;
    const pair = try catalog.toOffset(catalog.main_base, if (exe.profile.id == .japan_original) 0x801447A4 else 0x80145C88, body.len);
    const second = try @import("war_source.zig").address(body, pair);
    const off = try catalog.toOffset(catalog.main_base, second, body.len);
    if (off == 0 or body.len - off < 107) return error.TruncatedPortraitOrder;
    return compileRoster(allocator, exe.boot, resources, .{ .character_ids = body[off - 1 ..][0..108] });
}

fn compileRoster(
    allocator: std.mem.Allocator,
    slus: catalog.ExeImage,
    play_resources: []const catalog.PlayResource,
    portraits: Portraits,
) !Output {
    const roster_offset = (try seed.locate(slus.body, catalog.slus_base)).data_offset + seed.roster_field;

    var by_cid = std.AutoHashMap(u32, catalog.PlayResource).init(allocator);
    defer by_cid.deinit();
    for (play_resources) |res| {
        try by_cid.put(res.character_id, res);
    }

    const templates = try allocator.alloc(content.SourceTemplate, record_count);
    const provenance = try allocator.alloc(ProvenanceRecord, record_count);

    for (0..record_count) |i| {
        const off = roster_offset + i * record_stride;
        if (off + record_stride > slus.body.len) return error.SourceShort;
        const raw = slus.body[off .. off + record_stride];
        const cid = try catalog.readU32(raw, 0);
        const res = by_cid.get(cid);
        const name: ?[]const u8 = if (res) |r| r.name else null;
        const sprite_file: ?[]const u8 = if (res) |r| r.sprite_file else null;

        var inv: [content.inventory_capacity]content.InventorySeed = undefined;
        for (0..content.inventory_capacity) |k| {
            inv[k] = .{
                .id = try catalog.readU16(raw, 0x20 + 4 * k),
                .slot_flags = raw[0x22 + 4 * k],
                .uses = raw[0x23 + 4 * k],
            };
        }

        var charges: [4]u8 = undefined;
        @memcpy(&charges, raw[9..13]);
        var stats: [6]u8 = undefined;
        @memcpy(&stats, raw[0x10..0x16]);
        var growth: [6]u8 = undefined;
        @memcpy(&growth, raw[0x18..0x1E]);
        var element_coefficients: [5]u8 = undefined;
        @memcpy(&element_coefficients, raw[0x47..0x4C]);
        var opaque_tail: [2]u8 = undefined;
        @memcpy(&opaque_tail, raw[0x4E..0x50]);

        templates[i] = .{
            .row = @intCast(i),
            .id = cid,
            .name = name,
            .sprite_file = sprite_file,
            .portrait_index = switch (portraits) {
                .names => |names| unambiguousPortraitIndex(names, name),
                .character_ids => |ids| if (std.mem.indexOfScalar(u8, ids, std.math.cast(u8, cid) orelse return error.InvalidCharacterId)) |index| @intCast(index) else null,
            },
            .hp_max = try catalog.readU16(raw, 0x04),
            .hp_current = try catalog.readU16(raw, 0x06),
            .spell_index0 = raw[8],
            .spell_charges = charges,
            .level = raw[0x0D],
            .experience = try catalog.readU16(raw, 0x0E),
            .stats = stats,
            .status = raw[0x16],
            .opaque_17 = raw[0x17],
            .growth = growth,
            .opaque_1e = raw[0x1E],
            .inventory_count = raw[0x1F],
            .inventory = inv,
            .weapon_id = raw[0x44],
            .weapon_level = raw[0x45],
            .element_type = raw[0x46],
            .element_coefficients = element_coefficients,
            .rune_id = raw[0x4C],
            .rune_locked = raw[0x4D],
            .opaque_tail = opaque_tail,
        };
        provenance[i] = .{
            .row = @intCast(i),
            .off = off,
            .addr = catalog.slus_base + @as(u32, @intCast(off)),
        };
    }

    const roster: content.RosterTemplates = .{ .templates = templates };
    try roster.validate();

    return .{
        .templates = roster,
        .provenance = provenance,
        .slus_lba = slus.lba,
        .slus_size = slus.size,
        .slus_sha256 = slus.file_sha256,
    };
}

pub fn stableKey(allocator: std.mem.Allocator, character_id: u32, name: []const u8) ![]const u8 {
    for (name) |c| {
        if (c >= 0x80) {
            const cid: u8 = std.math.cast(u8, character_id) orelse return error.InvalidCharacterId;
            return @import("character_ids").partyKey(cid) orelse error.InvalidCharacterId;
        }
    }
    return @import("items.zig").stableId(allocator, name);
}

/// `main_tables.read_name_list("characters")`: 124 byte-packed names at 0x80170104..0x80170780.
pub fn readMainCharacterNames(allocator: std.mem.Allocator, main_body: []const u8) ![]const []const u8 {
    return characterNamesForLayout(allocator, main_body, .reference);
}

pub fn characterNamesForLayout(allocator: std.mem.Allocator, main_body: []const u8, layout: PartyLayout) ![]const []const u8 {
    const lo: usize = @intCast(layout.table(main_char_names_lo) - catalog.main_base);
    const hi: usize = @intCast(layout.table(main_char_names_hi) - catalog.main_base);
    if (hi > main_body.len) return error.SourceShort;
    var out: std.ArrayList([]const u8) = .empty;
    var i = lo;
    while (i < hi) {
        if (isNameListByte(main_body[i])) {
            var j = i;
            while (j < hi and isNameListByte(main_body[j])) j += 1;
            if (j - i >= 3 and j - i <= 20 and j < hi and main_body[j] == 0) {
                const decoded = try text.decodeText(allocator, main_body[i..j], 0);
                try out.append(allocator, decoded);
                i = j;
                continue;
            }
        }
        i += 1;
    }
    return out.toOwnedSlice(allocator);
}

fn isNameListByte(b: u8) bool {
    return (b >= 0x11 and b <= 0x2A) or (b >= 0x2B and b <= 0x44) or b == 0x53 or b == 0x5C or b == 0x10;
}

fn unambiguousPortraitIndex(portrait_names: []const []const u8, name: ?[]const u8) ?u16 {
    const target = name orelse return null;
    if (target.len == 0) return null;
    var hit: ?u16 = null;
    for (portrait_names, 0..) |candidate, idx| {
        if (std.mem.eql(u8, candidate, target)) {
            if (hit != null) return null;
            hit = @intCast(idx);
        }
    }
    return hit;
}

/// Emit character templates as ZON.
pub fn emitZon(allocator: std.mem.Allocator, out_data: Output) ![]const u8 {
    const InvRow = struct { id: u16, slot_flags: u8, uses: u8 };
    const CharRow = struct {
        row: u8,
        off: usize,
        addr: u32,
        id: u32,
        name: ?[]const u8,
        sprite_file: ?[]const u8,
        hp_max: u16,
        hp_current: u16,
        spell_index0: u8,
        spell_charges: [4]u8,
        level: u8,
        experience: u16,
        stats: [6]u8,
        status: u8,
        opaque_17: u8,
        growth: [6]u8,
        opaque_1e: u8,
        inventory_count: u8,
        inventory: [9]InvRow,
        weapon_id: u8,
        weapon_level: u8,
        element_type: u8,
        element_coefficients: [5]u8,
        rune_id: u8,
        rune_locked: u8,
        opaque_tail: [2]u8,
    };
    const rows = try allocator.alloc(CharRow, out_data.templates.templates.len);
    for (out_data.templates.templates, out_data.provenance, rows) |tpl, prov, *out| {
        var inv: [9]InvRow = undefined;
        for (tpl.inventory, &inv) |slot, *dst| {
            dst.* = .{ .id = slot.id, .slot_flags = slot.slot_flags, .uses = @intCast(slot.uses) };
        }
        out.* = .{
            .row = tpl.row,
            .off = prov.off,
            .addr = prov.addr,
            .id = tpl.id,
            .name = tpl.name,
            .sprite_file = tpl.sprite_file,
            .hp_max = tpl.hp_max,
            .hp_current = tpl.hp_current,
            .spell_index0 = tpl.spell_index0,
            .spell_charges = tpl.spell_charges,
            .level = tpl.level,
            .experience = tpl.experience,
            .stats = tpl.stats,
            .status = tpl.status,
            .opaque_17 = tpl.opaque_17,
            .growth = tpl.growth,
            .opaque_1e = tpl.opaque_1e,
            .inventory_count = tpl.inventory_count,
            .inventory = inv,
            .weapon_id = tpl.weapon_id,
            .weapon_level = tpl.weapon_level,
            .element_type = tpl.element_type,
            .element_coefficients = tpl.element_coefficients,
            .rune_id = tpl.rune_id,
            .rune_locked = tpl.rune_locked,
            .opaque_tail = tpl.opaque_tail,
        };
    }
    return zon.stringifyAlloc(allocator, rows);
}

test "template validation rejects out-of-range fields and duplicate ids" {
    var tpl = content.SourceTemplate{
        .row = 0,
        .id = 8,
        .name = "Hero",
        .sprite_file = "SHU.BIN",
        .portrait_index = 0,
        .hp_max = 17,
        .hp_current = 17,
        .spell_index0 = 0,
        .spell_charges = .{ 0, 0, 0, 0 },
        .level = 1,
        .experience = 0,
        .stats = .{ 13, 22, 18, 15, 12, 15 },
        .status = 0,
        .opaque_17 = 0,
        .growth = .{ 6, 7, 5, 7, 6, 6 },
        .opaque_1e = 0,
        .inventory_count = 0,
        .inventory = @splat(.{ .id = 0, .slot_flags = 0, .uses = 0 }),
        .weapon_id = 1,
        .weapon_level = 1,
        .element_type = 0,
        .element_coefficients = .{ 0, 0, 0, 0, 0 },
        .rune_id = 0,
        .rune_locked = 0,
        .opaque_tail = .{ 0, 0 },
    };
    tpl.level = 0;
    const bad = content.RosterTemplates{ .templates = &.{tpl} };
    try std.testing.expectError(error.InvalidTemplateCount, bad.validate());
}
