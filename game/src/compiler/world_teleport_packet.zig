//! Rebuild the two historical /2 service packets. Qualification metadata
//! carries pinned code evidence and explanatory fields, not catalogue rows.
//!
//! The qualification document and the emitted packet are the same named type:
//! rows the compiler fills (`sources`, `witnesses`, `destinations`, record
//! digests, ...) start as `null` in the curated input and the compiler assigns
//! typed values. Both wire formats are accepted on input (`nav.parseWire`);
//! the packet is always emitted as ZON.
const std = @import("std");
const catalog = @import("catalog.zig");
const disc = @import("disc.zig");
const items = @import("items.zig");
const nav = @import("world_navigation.zig");
const teleport = @import("world_teleport.zig");
const text = @import("text.zig");
const zon = @import("zon_fmt.zig");

const Allocator = std.mem.Allocator;
const Digest = std.crypto.hash.sha2.Sha256;
const base = items.main_base;

pub const Packets = struct { viki: []const u8, mirror: []const u8 };

pub const schema_viki = "suikoden-viki-destinations/2";
pub const schema_mirror = "suikoden-mirror-destinations/2";

pub const Point = struct { x: u16, y: u16 };

pub const Spawn = struct { domain: []const u8, x: u16, y: u16 };

pub const FileSource = struct {
    file: []const u8,
    lba: u32,
    size: u32,
    sha256: []const u8,
    body_sha256: ?[]const u8 = null,
    body_offset: ?u32 = null,
};

pub const Witness = struct {
    file: []const u8,
    sha256: []const u8,
    table_offset: u32,
    table_address: []const u8,
    labels_offset: u32,
    labels_address: []const u8,
    record_bytes: u32,
    table_matches_primary: bool,
    names_match_primary: bool,
};

pub const Table = struct {
    source: []const u8,
    offset: u32,
    address: []const u8,
    entry_bytes: u8,
    count: u8,
    fields: [4][]const u8,
    scan_bound: u8,
    scan_constant: []const u8,
    first_record: ?[4]u16 = null,
    last_record: ?[4]u16 = null,
};

pub const Labels = struct {
    offset: u32,
    address: []const u8,
    pointer_bytes: u8,
    count: u8,
    decoder: []const u8,
    names: ?[]const []const u8 = null,
};

pub const Unlock = struct {
    storage: []const u8,
    byte_index: u8,
    mask: u8,
    flag_id: []const u8,
};

/// One `scenario_id -> mask` row of the qualification's unlock coverage. The
/// source document keys this map by scenario id; ZON has no dynamic keys, so
/// the row is the wire form.
pub const UnlockMask = struct { id: []const u8, mask: u8 };

pub const UnlockSpace = struct {
    storage: []const u8,
    /// Scenario byte indices, in source order.
    bytes: ?[]const u16 = null,
    mask_values: []const u16,
    coverage: ?[]const UnlockMask = null,
    semantics: []const u8,
};

pub const ArrivalContract = struct {
    resolver: []const u8,
    trigger: []const u8,
    area: []const u8,
    world_camera: []const u8,
    units: []const u8,
};

pub const Word = struct { address: []const u8, word: []const u8, meaning: []const u8 };

pub const Op = struct { opcode: []const u8, offset: []const u8 };

pub const ModeSwitch = struct { opcode: []const u8, offset: []const u8, selector: u8 };

pub const Transition = struct {
    opcode: []const u8,
    offset: []const u8,
    selector: u8,
    index: u8,
    operands: []const u8,
};

pub const CallbackTable = struct {
    base: []const u8,
    offset: u32,
    index: u8,
    entry: []const u8,
    entries: []const []const u8,
};

pub const Actor = struct {
    entity: u8,
    character_id: u16,
    role: []const u8,
    x_half: u16,
    y_half: u16,
    talk_stream: []const u8,
};

pub const Admission = struct {
    kind: []const u8,
    source: []const u8,
    room: u8,
    actors: []const Actor,
    talk_streams: []const []const u8,
    dialogue_box: Op,
    mode_switch: ModeSwitch,
    transition: Transition,
    callback_table: CallbackTable,
    request_entry: []const u8,
    no_free_menu: bool,
    semantics: []const u8,
    evidence: []const []const u8,
};

pub const Widget = struct {
    object: []const u8,
    global: []const u8,
    list_builder: []const u8,
    input_handler: []const u8,
    eligibility: []const u8,
    apply: []const u8,
    close: []const u8,
    rows_per_page: u8,
    page_bound: []const u8,
    row_bound: []const u8,
    confirm_mask: []const []const u8,
    cancel_mask: []const []const u8,
    confirm_sound: []const u8,
    cancel_sound: []const u8,
    empty_list: []const u8,
    words: []const Word,
    admission_words: []const Word,
};

pub const Arrival = struct {
    kind: []const u8,
    area: []const u8,
    area_lba: u32,
    area_size: u32,
    area_sha256: []const u8,
    room: u8,
    source_spawn: Spawn,
    spawn: Spawn,
    world_camera: ?Spawn = null,
};

pub const RecordProvenance = struct {
    region_table: []const u8,
    record_offset: u32,
    record_stride: u8,
    kind: u8,
    room: u8,
    camera_x: u16,
    camera_y: u16,
    source_spawn: Point,
    command: u8,
    byte9: u8,
    byte10: u8,
};

pub const DescriptorProvenance = struct {
    table: []const u8,
    address: []const u8,
    index: u8,
};

pub const Provenance = struct {
    table_index: u8,
    record: RecordProvenance,
    descriptor: DescriptorProvenance,
};

pub const Destination = struct {
    id: []const u8,
    source_order: u8,
    name: []const u8,
    unlock: Unlock,
    region: u8,
    region_id: []const u8,
    point: u8,
    point_id: []const u8,
    arrival: Arrival,
    provenance: Provenance,
};

pub const Coverage = struct {
    destinations: usize,
    unlock_bytes: usize,
    unlock_bits: usize,
    regions: []const u16,
    areas: usize,
    rooms: []const u16,
    unresolved: usize,
};

pub const Viki = struct {
    schema: []const u8,
    id: []const u8,
    sources: ?[]const FileSource = null,
    witnesses: ?[]const Witness = null,
    table: Table,
    labels: Labels,
    unlock: UnlockSpace,
    arrival_contract: ArrivalContract,
    admission: Admission,
    widget: Widget,
    destinations: ?[]const Destination = null,
    coverage: ?Coverage = null,
    content_sha256: ?[]const u8 = null,
};

pub const GateExtra = struct {
    predicate: []const u8,
    dispatch: []const u8,
    dispatch_argument: u8,
    dispatch_table: []const u8,
    dispatch_entry: []const u8,
    reads: []const u8,
    mask: u8,
    scenario_byte: u8,
};

pub const Gate = struct {
    kind: []const u8,
    field: []const u8,
    world_mode_required: ?u8 = null,
    label: []const u8,
    extra: ?GateExtra = null,
};

pub const DestinationRule = struct {
    kind: []const u8,
    region: u8 = 0,
    room: u8 = 0,
    tier_source: ?[]const u8 = null,
    tiers: []const u16 = &.{},
    resolver: ?[]const u8 = null,
    region_source: ?[]const u8 = null,
    point_source: ?[]const u8 = null,
};

pub const Item = struct {
    id: []const u8,
    item_id: ?u16 = null,
    label: ?[]const u8 = null,
    category: ?u8 = null,
    category_label: []const u8,
    record_address: ?[]const u8 = null,
    record_hex: ?[]const u8 = null,
    handler: ?u8 = null,
    handler_address: ?[]const u8 = null,
    gate: Gate,
    destination: DestinationRule,
    payment: []const u8,
    consumption: []const u8,
    reusable: bool,
    admission: []const u8,
};

pub const Tier = struct {
    tier: u8,
    area_index: u8,
    area: []const u8,
    area_lba: u32,
    area_size: u32,
    area_sha256: []const u8,
    region: u8,
    room: u8,
    source_spawn: Spawn,
    spawn: Spawn,
};

pub const StoreBase = enum { game_state, area_state };

pub const Store = struct {
    address: []const u8,
    range: []const u8,
    base: StoreBase,
    width: u8,
    offset: i32,
};

pub const WriteAudit = struct {
    ranges: []const struct { start: []const u8, end: []const u8, label: []const u8 },
    game_state_allowance: []const u8,
    area_state_allowance: []const u8,
    stores: ?[]const Store = null,
    observation: []const u8,
};

pub const WorldMode = struct {
    field: []const u8,
    outside_value: u8,
    field_value: u8,
    outside_writers: []const []const u8,
    field_writers: []const []const u8,
    semantics: []const u8,
};

pub const MirrorCoverage = struct {
    items: usize,
    tiers: usize,
    distinct_tier_areas: usize,
    handlers: []const u16,
    unresolved: usize,
};

pub const Mirror = struct {
    schema: []const u8,
    id: []const u8,
    sources: ?[]const FileSource = null,
    item_handler_table: struct { address: []const u8, index_12: []const u8, index_13: []const u8 },
    items: ?[]const Item = null,
    tier_table: struct {
        address: []const u8,
        bytes: ?[]const u16 = null,
        count: u8,
        source: []const u8,
        semantics: []const u8,
    },
    tiers: ?[]const Tier = null,
    resolver: struct { address: []const u8, contract: []const u8 },
    world_mode: WorldMode,
    write_audit: WriteAudit,
    words: []const Word = &.{},
    coverage: ?MirrorCoverage = null,
    content_sha256: ?[]const u8 = null,
};

fn hex(value: u32, arena: Allocator) ![]const u8 {
    return std.fmt.allocPrint(arena, "0x{x:0>8}", .{value});
}

fn parseHex(value: []const u8) !u32 {
    if (!std.mem.startsWith(u8, value, "0x")) return error.InvalidTeleportQualification;
    return std.fmt.parseInt(u32, value[2..], 16);
}

fn checkWords(rows: []const Word, data: []const u8, load_base: u32) !void {
    for (rows) |row| {
        if (try catalog.vword(data, load_base, try parseHex(row.address)) != try parseHex(row.word))
            return error.ChangedTeleportInstruction;
    }
}

fn spawn(domain: []const u8, point: anytype) Spawn {
    return .{ .domain = domain, .x = point.x, .y = point.y };
}

fn hashString(hash: *Digest, bytes: []const u8) void {
    hash.update(bytes);
    hash.update(&.{0});
}

fn writeSpawn(hash: *Digest, coordinates: anytype) void {
    var pair: [4]u8 = undefined;
    std.mem.writeInt(u16, pair[0..2], coordinates.x, .little);
    std.mem.writeInt(u16, pair[2..4], coordinates.y, .little);
    hash.update(&pair);
}

fn checkStageAdmission(arena: Allocator, primary: []const u8) !void {
    const area = @import("region.zig");
    const room = (try area.roomRecord(primary, 2)) orelse return error.ChangedVikiAdmission;
    const entities = try area.roomEntities(arena, primary, room);
    if (entities.len <= 9) return error.ChangedVikiAdmission;
    for ([_]usize{ 7, 9 }, [_]u16{ 3, 1 }, [_]usize{ 0x499f8, 0x49a04 }) |index, flags, talk| {
        const entity = entities[index];
        if (entity.id != 97 or entity.flags != flags or entity.stream_offsets[2] != talk) return error.ChangedVikiAdmission;
    }
    const overlay = 0x80010000;
    const root = try catalog.toOffset(overlay, try catalog.readU32(primary, 0), primary.len);
    const table = try catalog.readU32(primary, root + 0x10);
    if (table != 0x80014334 or try catalog.vword(primary, overlay, table + 12) != 0x800136b4 or
        primary.len < 0x49a25 or !std.mem.eql(u8, primary[0x49a1e..0x49a25], &.{ 0x2f, 0x82, 0xfc, 0x43, 0xff, 3, 0xfd }))
        return error.ChangedVikiAdmission;
}

fn vikiPacket(arena: Allocator, packet: *Viki, content: teleport.Catalogue, main: []const u8, file_entries: []const catalog.CatalogEntry, primary: []const u8, stage_hashes: [teleport.stages.len][]const u8) !void {
    if (!std.mem.eql(u8, packet.schema, schema_viki)) return error.InvalidTeleportQualification;
    const n = content.viki.len;
    try checkWords(packet.widget.words, primary, 0x80010000);
    try checkWords(packet.widget.admission_words, primary, 0x80010000);
    try checkStageAdmission(arena, primary);

    var sources: [teleport.stages.len]FileSource = undefined;
    var witnesses: [2]Witness = undefined;
    for (teleport.stages, &sources, 0..) |stage, *source, i| {
        const entry = try catalog.findEntry(file_entries, stage.path);
        source.* = .{
            .file = entry.path,
            .lba = @intCast(entry.lba),
            .size = @intCast(entry.size),
            .sha256 = stage_hashes[i],
        };
        if (i > 0) witnesses[i - 1] = .{
            .file = entry.path,
            .sha256 = stage_hashes[i],
            .table_offset = @intCast(stage.records),
            .table_address = try hex(@intCast(0x80010000 + stage.records), arena),
            .labels_offset = @intCast(stage.labels),
            .labels_address = try hex(@intCast(0x80010000 + stage.labels), arena),
            .record_bytes = @intCast(n * 4),
            .table_matches_primary = true,
            .names_match_primary = true,
        };
    }
    packet.sources = try arena.dupe(FileSource, &sources);
    packet.witnesses = try arena.dupe(Witness, &witnesses);
    packet.table.first_record = recordValues(content.viki[0]);
    packet.table.last_record = recordValues(content.viki[n - 1]);

    var names: [37][]const u8 = undefined;
    var destinations: [37]Destination = undefined;
    var unlocks: [240]u8 = @splat(0);
    var regions: [12]bool = @splat(false);
    var rooms: [64]bool = @splat(false);
    var areas: std.StringHashMapUnmanaged(void) = .empty;
    var masks: std.ArrayList(UnlockMask) = .empty;
    var digest: Digest = .init(.{});
    for (content.viki, &names, &destinations) |row, *name, *output| {
        const id = try std.fmt.allocPrint(arena, "viki_destination_{d:0>2}", .{row.source_order});
        const region_id = try std.fmt.allocPrint(arena, "region_{d:0>2}", .{row.region});
        const point_id = try std.fmt.allocPrint(arena, "{s}_point_{d:0>2}", .{ region_id, row.point });
        const flag_id = try std.fmt.allocPrint(arena, "scenario_{d:0>4}", .{row.scenario_byte});
        name.* = row.name;
        if (unlocks[row.scenario_byte] & row.mask != 0 or row.arrival.room >= rooms.len) return error.InvalidVikiPacket;
        unlocks[row.scenario_byte] |= row.mask;
        regions[row.region] = true;
        rooms[row.arrival.room] = true;
        try areas.put(arena, row.arrival.area, {});
        for ([_][]const u8{ id, row.name, region_id, point_id }) |bytes| hashString(&digest, bytes);
        digest.update(&.{ row.scenario_byte, row.mask, row.region, row.point, row.arrival.room, 0 });
        writeSpawn(&digest, row.arrival.source_spawn);
        hashString(&digest, row.arrival.area);
        const point_table = try catalog.vword(main, base, 0x80170064 + 4 * @as(u32, row.region));
        const record_offset = try catalog.toOffset(base, point_table + 14 * @as(u32, row.point), main.len);
        const loader_table = try catalog.vword(main, base, 0x8016f67c + 4 * @as(u32, row.region));
        const descriptor = try catalog.vword(main, base, loader_table + 4 * @as(u32, row.point));
        output.* = .{
            .id = id,
            .source_order = row.source_order,
            .name = row.name,
            .unlock = .{
                .storage = "scenario",
                .byte_index = row.scenario_byte,
                .mask = row.mask,
                .flag_id = flag_id,
            },
            .region = row.region,
            .region_id = region_id,
            .point = row.point,
            .point_id = point_id,
            .arrival = .{
                .kind = "field",
                .area = row.arrival.area,
                .area_lba = @intCast(row.arrival.area_lba),
                .area_size = @intCast(row.arrival.area_size),
                .area_sha256 = row.arrival.area_sha256,
                .room = row.arrival.room,
                .source_spawn = spawn("half_cell", row.arrival.source_spawn),
                .spawn = spawn("field_pixel", row.arrival.spawn),
                .world_camera = spawn("world_cell", row.world_camera),
            },
            .provenance = .{
                .table_index = row.source_order,
                .record = .{
                    .region_table = try hex(point_table, arena),
                    .record_offset = @intCast(record_offset),
                    .record_stride = 14,
                    .kind = main[record_offset],
                    .room = row.arrival.room,
                    .camera_x = row.world_camera.x,
                    .camera_y = row.world_camera.y,
                    .source_spawn = .{ .x = row.arrival.source_spawn.x, .y = row.arrival.source_spawn.y },
                    .command = main[record_offset + 8],
                    .byte9 = main[record_offset + 9],
                    .byte10 = main[record_offset + 10],
                },
                .descriptor = .{
                    .table = try hex(loader_table, arena),
                    .address = try hex(descriptor, arena),
                    .index = row.point,
                },
            },
        };
    }
    packet.labels.names = try arena.dupe([]const u8, &names);
    packet.destinations = try arena.dupe(Destination, &destinations);
    var counts: std.ArrayList(u16) = .empty;
    for (unlocks, 0..) |mask, i| {
        if (mask == 0) continue;
        try counts.append(arena, @intCast(i));
        try masks.append(arena, .{
            .id = try std.fmt.allocPrint(arena, "scenario_{d:0>4}", .{i}),
            .mask = mask,
        });
    }
    packet.unlock.bytes = counts.items;
    packet.unlock.coverage = masks.items;
    packet.coverage = .{
        .destinations = n,
        .unlock_bytes = counts.items.len,
        .unlock_bits = n,
        .regions = try included(arena, &regions),
        .areas = areas.count(),
        .rooms = try included(arena, &rooms),
        .unresolved = 0,
    };
    packet.content_sha256 = try arena.dupe(u8, &std.fmt.bytesToHex(digest.finalResult(), .lower));
}

fn included(arena: Allocator, present: []const bool) ![]const u16 {
    var result: std.ArrayList(u16) = .empty;
    for (present, 0..) |active, index| if (active) try result.append(arena, @intCast(index));
    return result.items;
}

fn recordValues(row: teleport.Viki) [4]u16 {
    return .{ row.scenario_byte, row.mask, row.region, row.point };
}

fn auditStores(arena: Allocator, audit: *WriteAudit, main: []const u8, primary: []const u8) !void {
    var stores: std.ArrayList(Store) = .empty;
    for (audit.ranges) |range| {
        const low = try parseHex(range.start);
        const high = try parseHex(range.end);
        if (low >= high or (high - low) % 4 != 0 or high - low > 1024) return error.InvalidTeleportQualification;
        const load_base = if (low >= base) base else 0x80010000;
        const data = if (low >= base) main else primary;
        var state: [32]?StoreBase = @splat(null);
        var upper: [32]u16 = @splat(0);
        var pc = low;
        while (pc < high) : (pc += 4) {
            const insn = try catalog.vword(data, load_base, pc);
            const opcode = insn >> 26;
            const rs = (insn >> 21) & 31;
            const rt = (insn >> 16) & 31;
            const immediate: u16 = @truncate(insn);
            const offset: i16 = @bitCast(immediate);
            switch (opcode) {
                0 => {},
                0x0f => {
                    upper[rt] = immediate;
                    state[rt] = null;
                },
                0x23 => {
                    const address = (@as(u32, upper[rs]) << 16) +% @as(u32, @bitCast(@as(i32, offset)));
                    state[rt] = switch (address) {
                        0x8017db24, 0x80084800 => .game_state,
                        0x8017be20 => .area_state,
                        else => null,
                    };
                },
                0x28, 0x29, 0x2b => if (state[rs]) |target| {
                    const width: u8 = if (opcode == 0x28) 1 else if (opcode == 0x29) 2 else 4;
                    try stores.append(arena, .{
                        .address = try hex(pc, arena),
                        .range = range.label,
                        .base = target,
                        .width = width,
                        .offset = offset,
                    });
                },
                else => state[rt] = null,
            }
        }
    }
    if (stores.items.len != 14) return error.ChangedTeleportAudit;
    audit.stores = stores.items;
}

fn mirrorPacket(arena: Allocator, packet: *Mirror, content: teleport.Catalogue, main: catalog.ExeImage, primary: []const u8) !void {
    if (!std.mem.eql(u8, packet.schema, schema_mirror)) return error.InvalidTeleportQualification;
    try checkWords(packet.words, main.body, base);
    try auditStores(arena, &packet.write_audit, main.body, primary);
    packet.sources = try arena.dupe(FileSource, &.{.{
        .file = "MAIN.EXE",
        .lba = @intCast(main.lba),
        .size = @intCast(main.size),
        .sha256 = try arena.dupe(u8, &main.file_sha256),
        .body_sha256 = try arena.dupe(u8, &main.body_sha256),
        .body_offset = base - catalog.slus_base,
    }});

    const source_items = packet.items orelse return error.InvalidTeleportQualification;
    if (source_items.len != 2) return error.InvalidTeleportQualification;
    const item_data = try arena.dupe(Item, source_items);
    var handlers: [2]u16 = undefined;
    var digest: Digest = .init(.{});
    for (item_data, [_]u8{ 81, 73 }, [_]u8{ content.mirror_required_world_mode, 0 }, &handlers) |*entry, id, mode, *handler| {
        const address = try catalog.vword(main.body, base, 0x80167658 + 4 * @as(u32, id));
        const offset = try catalog.toOffset(base, address, main.body.len);
        if (main.body.len - offset < 32) return error.InvalidTeleportItem;
        const record = main.body[offset..][0..32];
        const name = try text.decodeText(arena, record[0..0x1c], 0);
        if (record[0x1c] != 8 or record[0x1f] != (if (id == 81) @as(u8, 13) else 12))
            return error.InvalidTeleportItem;
        const addr = try catalog.vword(main.body, base, 0x80167928 + 4 * @as(u32, record[0x1f]));
        handler.* = record[0x1f];
        entry.item_id = id;
        entry.label = name;
        entry.category = record[0x1c];
        entry.record_address = try hex(address, arena);
        entry.record_hex = try arena.dupe(u8, &std.fmt.bytesToHex(record.*, .lower));
        entry.handler = record[0x1f];
        entry.handler_address = try hex(addr, arena);
        entry.gate.world_mode_required = mode;
        hashString(&digest, entry.id);
        digest.update(&.{ id, record[0x1c], record[0x1f], mode });
        hashString(&digest, name);
    }
    packet.items = item_data;
    var area_set: std.StringHashMapUnmanaged(void) = .empty;
    var tiers: [5]Tier = undefined;
    var indices: [5]u16 = undefined;
    for (content.mirror_tiers, &tiers, &indices) |tier, *row, *index| {
        index.* = tier.area_index;
        try area_set.put(arena, tier.arrival.area, {});
        hashString(&digest, tier.arrival.area);
        digest.update(&.{ tier.tier, tier.area_index, tier.region, tier.arrival.room });
        writeSpawn(&digest, tier.arrival.source_spawn);
        row.* = .{
            .tier = tier.tier,
            .area_index = tier.area_index,
            .area = tier.arrival.area,
            .area_lba = @intCast(tier.arrival.area_lba),
            .area_size = @intCast(tier.arrival.area_size),
            .area_sha256 = tier.arrival.area_sha256,
            .region = tier.region,
            .room = tier.arrival.room,
            .source_spawn = spawn("half_cell", tier.arrival.source_spawn),
            .spawn = spawn("field_pixel", tier.arrival.spawn),
        };
    }
    const escape_mask = try catalog.vword(main.body, base, 0x80141cb8);
    digest.update(&.{@truncate(escape_mask)});
    packet.tiers = try arena.dupe(Tier, &tiers);
    packet.tier_table.bytes = try arena.dupe(u16, &indices);
    packet.coverage = .{
        .items = item_data.len,
        .tiers = tiers.len,
        .distinct_tier_areas = area_set.count(),
        .handlers = try arena.dupe(u16, &handlers),
        .unresolved = 0,
    };
    packet.content_sha256 = try arena.dupe(u8, &std.fmt.bytesToHex(digest.finalResult(), .lower));
}

pub fn compile(io: std.Io, arena: Allocator, image: *disc.Image, entries: []const catalog.CatalogEntry, viki_qualification: []const u8, mirror_qualification: []const u8) !Packets {
    const content = try teleport.compile(io, arena, image, entries);
    const main = try catalog.loadMain(io, arena, image, entries);
    const entry = try catalog.findEntry(entries, teleport.stages[0].path);
    const primary = try image.extract(io, arena, entry.lba, entry.size);
    var stage_hashes: [teleport.stages.len][]const u8 = undefined;
    for (teleport.stages, 0..) |stage, i| {
        const data = if (i == 0) primary else blk: {
            const stage_entry = try catalog.findEntry(entries, stage.path);
            break :blk try image.extract(io, arena, stage_entry.lba, stage_entry.size);
        };
        stage_hashes[i] = try arena.dupe(u8, &catalog.sha256Hex(data));
    }
    var viki = try nav.parseWire(Viki, arena, viki_qualification);
    var mirror = try nav.parseWire(Mirror, arena, mirror_qualification);
    try vikiPacket(arena, &viki, content, main.body, entries, primary, stage_hashes);
    try mirrorPacket(arena, &mirror, content, main, primary);
    return .{
        .viki = try zon.stringifyCompactAlloc(arena, viki),
        .mirror = try zon.stringifyCompactAlloc(arena, mirror),
    };
}
