//! Compile the canonical embedded Lake Toran movement/point packet.
//! Board-event lowering remains field-owned; retained board evidence is
//! checked against the currently selected disc before publication.
//!
//! The curated qualification and the emitted packet are the same named type:
//! `points`, `point_rules` and `water` are `null` in the input and are filled
//! from the disc. Input may be ZON or legacy JSON (`nav.parseWire`); the packet
//! is always emitted as ZON.
const std = @import("std");
const catalog = @import("catalog.zig");
const disc = @import("disc.zig");
const maps = @import("world_maps.zig");
const nav = @import("world_navigation.zig");
const sources = @import("world_points.zig");
const zon = @import("zon_fmt.zig");
const base = @import("items.zig").main_base;
const Allocator = std.mem.Allocator;
const Digest = std.crypto.hash.sha2.Sha256;

pub const schema = "suikoden-campaign-boat-water/1";

pub const Point = struct {
    index: u16,
    id: []const u8,
    kind: u8,
    x: i32,
    y: i32,
    room: u8,
    spawn_x: u16,
    spawn_y: u16,
    destination: ?[]const u8,
};

pub const Clause = struct { tier: ?u8 = null, story_index: u8, mask: u8, present: bool };

pub const PointRule = struct { kind: u8, handler: []const u8, always: ?bool = null, clauses: []const Clause };

/// `travel/boat/data.zig` term kinds; the tags are the runtime wire names.
pub const TermKind = enum { story_mask_set, story_mask_clear, hero_x_range, hero_y_range, input_mask };

pub const Term = struct {
    kind: TermKind,
    index: u8 = 0,
    mask: u8 = 0,
    lower: u8 = 0,
    upper: u8 = 0,
    input: u16 = 0,
};

pub const Fragment = struct {
    offset: u32,
    /// Hex text of the fourteen source bytes, not a byte slice.
    bytes: []const u8,
    mode_operand: u8,
    mode_value: u8,
    wait_format: u8,
    coord_opcode: u8,
    x: i32,
    y: i32,
};

pub const Outcome = struct {
    world_mode: ?u8 = null,
    vessel: bool,
    camera_x: i32 = 0,
    camera_y: i32 = 0,
};

pub const SlotGuard = struct { normal: u8, upgraded: u8 };

pub const Board = struct {
    id: []const u8,
    file: []const u8,
    sha256: []const u8,
    room: u8,
    entry: u8,
    record_offset: u32,
    stream_offset: u32,
    predicate: []const Term,
    pre_choice_mode_write: bool,
    fragment: Fragment,
    board: Outcome,
    decline: Outcome,
    sprite_slot: SlotGuard,
};

pub const ModeValue = struct { operand: u8, value: u8, name: []const u8 };

pub const FieldRequest = struct {
    address: []const u8,
    installs: []const u8,
    game_state_flag_1d5e: u8,
    game_state_flag_1d5f: u8,
};

pub const Cleanup = struct { address: []const u8, world_mode: u8, selector: u8 };

pub const Mode = struct {
    address: []const u8,
    values: []const ModeValue,
    selector_address: []const u8,
    foot_selector: u8,
    field_request: FieldRequest,
    cleanup: Cleanup,
};

pub const Upgrade = struct { address: []const u8, mask: u8 };

pub const WaterGuard = struct { passable_max: u16, special_first: u16, special_last: u16 };

pub const Maelstrom = struct {
    stages: []const []const u8,
    predicate: []const u8,
    request: []const u8,
    producer: []const u8,
    accept_branch: []const u8,
    request_branch: []const u8,
};

pub const Facing = struct {
    saved_field_facing_address: []const u8,
    domain: u8,
    teardown: []const u8,
    sprite_constructor: []const u8,
    hero_constructor: []const u8,
};

pub const MaskEntry = struct { index: u8, mask: u16 };

pub const Initial = struct {
    movement_heading: u8,
    movement_heading_name: []const u8,
    sprite_prior_heading_byte: u8,
};

pub const Guards = struct {
    upgrade: Upgrade,
    sprite_slot: SlotGuard,
    water: WaterGuard,
    maelstrom: Maelstrom,
    facing: Facing,
    scenario_base: u16,
    input_mask_table: []const MaskEntry,
    initial: Initial,
};

pub const Anchor = struct { address: []const u8, word: []const u8, meaning: []const u8 };

pub const Source = struct { file: []const u8, lba: u32, size: u32, sha256: []const u8 };

pub const Sources = struct { main: Source, water: Source, boards: []const Source };

pub const Probe = struct { x: i32, y: i32, codes: [4]u16 };

pub const Water = struct {
    width: u16,
    height: u16,
    threshold: u16,
    codes_sha256: []const u8,
    probe: Probe,
    codes: []const u16,
};

pub const Points = struct { points_sha256: []const u8, rows: []const Point };

pub const Packet = struct {
    schema: []const u8,
    id: []const u8,
    region: u8,
    sources: Sources,
    water: ?Water = null,
    points: ?Points = null,
    point_rules: ?[]const PointRule = null,
    boards: []const Board,
    mode: Mode,
    guards: Guards,
    anchors: []const Anchor,
    limits: []const []const u8,
};

const Predicate = struct {
    const Pending = struct { tier: ?u8, byte: u16, mask: ?u16 = null, invert: bool = false };
    clauses: std.ArrayList(Clause) = .empty,
    pending: ?Pending = null,
    tier: ?u8 = null,
    immediate: ?i32 = null,
    always: ?bool = null,

    fn close(self: *Predicate, arena: Allocator) !void {
        if (self.pending) |clause| {
            if (clause.mask) |mask| {
                if (mask == 0 or clause.byte < 0x190 or clause.byte - 0x190 >= 240)
                    return error.InvalidBoatPointClause;
                try self.clauses.append(arena, .{
                    .tier = clause.tier,
                    .story_index = @intCast(clause.byte - 0x190),
                    .mask = @intCast(mask),
                    .present = !clause.invert,
                });
            }
        }
        self.pending = null;
    }

    fn inspect(self: *Predicate, arena: Allocator, word: u32, delay: bool) !void {
        const op = word >> 26;
        const rs = (word >> 21) & 31;
        const rt = (word >> 16) & 31;
        const rd = (word >> 11) & 31;
        const imm: u16 = @truncate(word);
        const signed: i16 = @bitCast(imm);
        switch (op) {
            0x24 => if (imm == 0x34) {
                self.immediate = null;
            } else {
                try self.close(arena);
                self.pending = .{ .tier = self.tier, .byte = imm };
            },
            0x0d, 0x08, 0x09 => {
                self.immediate = if (op == 0x0d) imm else signed;
                if (delay and rs == 0 and rt == 2 and imm == 1 and op != 0x08) self.always = true;
            },
            0x05 => if (rt == 0) {
                self.tier = 0;
            } else if (self.immediate) |value| {
                if (0 <= value and value <= 4) self.tier = @intCast(value);
            },
            0x0c => if (self.pending) |*clause| {
                clause.mask = imm;
            },
            0x0e, 0x0b => if (self.pending) |*clause| {
                if (imm == 1) clause.invert = !clause.invert;
            },
            0 => if (word & 63 == 0x21 and delay and rd == 2 and rs == 0 and rt == 0 and self.always == null) {
                self.always = false;
            },
            else => {},
        }
    }
};

fn decodeRules(arena: Allocator, main: []const u8) ![]const PointRule {
    var result: std.ArrayList(PointRule) = .empty;
    for (0..13) |kind| {
        const address = try catalog.vword(main, base, 0x8016f37c + 4 * @as(u32, @intCast(kind)));
        if (kind == 8) {
            if (address != 0) return error.InvalidBoatPointTerminator;
            continue;
        }
        if (address == 0) return error.MissingBoatPointHandler;
        var predicate: Predicate = .{};
        var delay: enum { none, branch, return_register } = .none;
        for (0..24) |i| {
            const word = try catalog.vword(main, base, address + 4 * @as(u32, @intCast(i)));
            try predicate.inspect(arena, word, delay != .none);
            if (delay != .none) {
                try predicate.close(arena);
                if (delay == .return_register) break;
                delay = .none;
            } else if (word >> 26 == 0 and word & 63 == 8) {
                delay = .return_register;
            } else if (word >> 26 == 2) {
                delay = .branch;
            }
        }
        try predicate.close(arena);
        if (kind == 1 and predicate.always != false) return error.InvalidBoatPointRule;
        try result.append(arena, .{
            .kind = @intCast(kind),
            .handler = try std.fmt.allocPrint(arena, "0x{X:0>8}", .{address}),
            .always = predicate.always,
            .clauses = predicate.clauses.items,
        });
    }
    return result.items;
}

fn lakePoints(arena: Allocator, directory: sources.RegionDirectory) ![]const Point {
    var result: std.ArrayList(Point) = .empty;
    for (directory.points, 0..) |point, index| {
        const camera = point.camera;
        if (camera.column == 0 and camera.row == 0) continue;
        if (index >= directory.field_sources.len) return error.MissingBoatPointSlot;
        const destination = if (directory.field_sources[index]) |file| label: {
            const last = std.mem.lastIndexOfScalar(u8, file.path, '/') orelse return error.InvalidBoatPointSource;
            const name = file.path[last + 1 ..];
            if (!std.mem.endsWith(u8, name, ".BIN")) return error.InvalidBoatPointSource;
            break :label try std.ascii.allocLowerString(arena, name[0 .. name.len - 4]);
        } else null;
        try result.append(arena, .{
            .index = @intCast(index),
            .id = try std.fmt.allocPrint(arena, "region_j_point_{d:0>2}", .{index}),
            .kind = @backingInt(point.kind),
            .x = camera.column,
            .y = camera.row,
            .room = point.room_number,
            .spawn_x = @as(u16, point.spawn_half_cells.x) * 8,
            .spawn_y = @as(u16, point.spawn_half_cells.y) * 8,
            .destination = destination,
        });
    }
    return result.items;
}

fn pointsDigest(rows: []const Point) [64]u8 {
    var digest: Digest = .init(.{});
    for (rows) |point| {
        digest.update(point.id);
        digest.update(&.{0});
        var data: [14]u8 = undefined;
        data[0] = point.kind;
        std.mem.writeInt(i32, data[1..5], point.x, .little);
        std.mem.writeInt(i32, data[5..9], point.y, .little);
        data[9] = point.room;
        std.mem.writeInt(u16, data[10..12], point.spawn_x, .little);
        std.mem.writeInt(u16, data[12..14], point.spawn_y, .little);
        digest.update(&data);
        digest.update(point.destination orelse "");
        digest.update(&.{0});
    }
    return std.fmt.bytesToHex(digest.finalResult(), .lower);
}

fn checkSource(entry: catalog.CatalogEntry, data: []const u8, pin: Source) !void {
    if (!std.mem.eql(u8, entry.path, pin.file) or entry.lba != pin.lba or entry.size != pin.size or
        !std.mem.eql(u8, &catalog.sha256Hex(data), pin.sha256)) return error.ChangedLakeSource;
}

pub fn compile(io: std.Io, arena: Allocator, image: *disc.Image, entries: []const catalog.CatalogEntry, qualification: []const u8) ![]const u8 {
    var packet = try nav.parseWire(Packet, arena, qualification);
    if (!std.mem.eql(u8, packet.schema, schema)) return error.InvalidLakeQualification;
    const main_entry = try catalog.findEntry(entries, "MAIN.EXE");
    const exe = try @import("items.zig").mainFile(io, arena, image);
    try checkSource(main_entry, exe, packet.sources.main);
    const main = exe[catalog.psx_header_size..];
    for (packet.anchors) |anchor| {
        const address = try std.fmt.parseInt(u32, anchor.address, 0);
        const word = try std.fmt.parseInt(u32, anchor.word, 0);
        if (try catalog.vword(main, base, address) != word) return error.ChangedLakeInstruction;
    }
    for (packet.sources.boards) |pin| {
        const entry = try catalog.findEntry(entries, pin.file);
        const data = try image.extract(io, arena, entry.lba, entry.size);
        try checkSource(entry, data, pin);
        for (packet.boards) |board| {
            if (!std.mem.eql(u8, board.file, pin.file)) continue;
            if (!std.mem.eql(u8, board.sha256, pin.sha256) or board.fragment.bytes.len % 2 != 0)
                return error.InvalidBoatBoardQualification;
            var fragment: [32]u8 = undefined;
            const bytes = fragment[0..@min(fragment.len, board.fragment.bytes.len / 2)];
            if (bytes.len * 2 != board.fragment.bytes.len) return error.InvalidBoatBoardQualification;
            _ = try std.fmt.hexToBytes(bytes, board.fragment.bytes);
            const at = board.fragment.offset;
            if (at > data.len or data.len - at < bytes.len or !std.mem.eql(u8, bytes, data[at..][0..bytes.len]))
                return error.ChangedBoardingFragment;
        }
    }
    const lake = try maps.load(io, arena, image, entries, .j);
    if (!std.mem.eql(u8, lake.source.path, packet.sources.water.file) or lake.source.lba != packet.sources.water.lba or
        lake.source.size != packet.sources.water.size or !std.mem.eql(u8, &lake.source.sha256, packet.sources.water.sha256))
        return error.ChangedLakeSource;
    const dims = lake.map.header.dimensions;
    const codes = try arena.alloc(u16, lake.map.cells.len);
    const little_endian = try arena.alloc(u8, codes.len * 2);
    for (codes, lake.map.cells, 0..) |*code, tile, i| {
        code.* = @backingInt(tile);
        std.mem.writeInt(u16, little_endian[i * 2 ..][0..2], code.*, .little);
    }
    const code_sha = catalog.sha256Hex(little_endian);
    if (!std.mem.eql(u8, &code_sha, "e1e363417ee8032ab395c356f719b93fd3a8552e97022a329c697f92b6d54da3"))
        return error.UnqualifiedLakeTileCodes;
    const x = 36;
    const y = 59;
    var probe: [4]u16 = undefined;
    for (&probe, [_][2]i8{ .{ 0, -1 }, .{ 1, 0 }, .{ 0, 1 }, .{ -1, 0 } }) |*code, delta| {
        const index = dims.index(.{ .column = @intCast(x + 10 + delta[0]), .row = @intCast(y + 8 + delta[1]) }) orelse return error.InvalidBoatProbe;
        code.* = codes[index];
    }
    const dirs = try sources.decode(arena, main, entries);
    const points = try lakePoints(arena, dirs[9]);
    const points_sha = pointsDigest(points);
    if (!std.mem.eql(u8, &points_sha, "8d1ef51a82bc1c28f60bfb58ca951fae7a2b809ca59c2db116ad59c64d9950e8"))
        return error.UnqualifiedLakePoints;
    packet.points = .{ .points_sha256 = try arena.dupe(u8, &points_sha), .rows = points };
    packet.point_rules = try decodeRules(arena, main);
    packet.water = .{
        .width = dims.columns,
        .height = dims.rows,
        .threshold = lake.map.header.movement_threshold,
        .codes_sha256 = try arena.dupe(u8, &code_sha),
        .probe = .{ .x = x, .y = y, .codes = probe },
        .codes = codes,
    };
    return zon.stringifyCompactAlloc(arena, packet);
}
