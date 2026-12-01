//! Native region BGM and jukebox compiler -- the Zig counterpart of
//! `kit/tools/export_region_bgm.py` and `kit/tools/jukebox_music.py`. The
//! Python exporter stays the reference oracle; `make test-region-bgm-compiler`
//! regenerates the reference from the same disc and `cmp`s the manifest and
//! every WAV byte-for-byte.
//!
//! Audio compilation (`compileWithRoomInput`) is decoupled from room
//! enumeration and event bytecode decoding via the narrow
//! `suikoden-room-music-input/1` data contract (`RoomMusicInput` /
//! `parseRoomMusicInput`). It consumes only MAIN.EXE's selector table at
//! `0x80171C2C`, the `.8` stream directory, `region_fallback`, Kasios's
//! playlist order from `SD_TEST.BIN` (`jukebox.playlistIndices`), and the
//! three natively synthesized Kasios tracks (`jukebox.renderAll`).
//!
//! The standalone `compile` entry point keeps the self-contained disc room
//! census (`discoverAreaRooms` + `collectRoomMusicSelectors`) and delegates
//! directly to `compileWithRoomInput`.

const std = @import("std");
const audio = @import("audio.zig");
const catalog_reader = @import("catalog.zig");
const disc = @import("disc.zig");
const identity = @import("identity.zig");
const items = @import("items.zig");
const jukebox = @import("jukebox.zig");
const zon = @import("zon_fmt.zig");

const schema_name = "suikoden-region-bgm/1";
pub const room_music_input_schema = "suikoden-room-music-input/1";
const selector_table_va: u32 = 0x80171C2C;
const selector_count = 256;
const room_record_size = 16;
const entity_stride = 24;
/// `area_scene.MAX_MAP_DIM` — tiles per side.
const max_map_dim = 256;

const region_fallback = [13]struct { reg: u8, index: u64 }{
    .{ .reg = 'a', .index = 5 },
    .{ .reg = 'b', .index = 12 },
    .{ .reg = 'c', .index = 15 },
    .{ .reg = 'd', .index = 18 },
    .{ .reg = 'e', .index = 22 },
    .{ .reg = 'f', .index = 25 },
    .{ .reg = 'g', .index = 26 },
    .{ .reg = 'h', .index = 27 },
    .{ .reg = 'i', .index = 27 },
    .{ .reg = 'j', .index = 12 },
    .{ .reg = 'k', .index = 18 },
    .{ .reg = 's', .index = 5 },
    .{ .reg = 'z', .index = 4 },
};

/// `export_opening_field_package.AREA_DESCRIPTORS` seeds (fname, rooms).
const AreaDescriptor = struct { fname: []const u8, seeds: []const u8, scripted_seeds: []const u8 = &.{} };
const area_descriptors = [_]AreaDescriptor{
    .{ .fname = "/VAA.BIN", .seeds = &.{ 0, 2, 10 } },
    .{ .fname = "/VA1.BIN", .seeds = &.{ 0, 17 } },
    .{ .fname = "/VA2.BIN", .seeds = &.{0} },
    .{ .fname = "/VA4.BIN", .seeds = &.{0} },
    .{ .fname = "/VA7.BIN", .seeds = &.{0} },
    .{ .fname = "/VA6.BIN", .seeds = &.{ 1, 2 } },
    .{ .fname = "/VB6.BIN", .seeds = &.{0} },
    .{ .fname = "/VA3.BIN", .seeds = &.{0} },
    .{ .fname = "/VA8.BIN", .seeds = &.{ 0, 9 } },
    .{ .fname = "/VA5.BIN", .seeds = &.{0} },
    .{ .fname = "/VB1.BIN", .seeds = &.{0} },
    .{ .fname = "/VB2.BIN", .seeds = &.{0} },
    .{ .fname = "/VB3.BIN", .seeds = &.{0} },
    .{ .fname = "/VB5.BIN", .seeds = &.{0} },
    .{ .fname = "/VAAD.BIN", .seeds = &.{0} },
    .{ .fname = "/VB5G.BIN", .seeds = &.{1} },
    .{ .fname = "/VB7D.BIN", .seeds = &.{ 0, 1 } },
    .{ .fname = "/VB8.BIN", .seeds = &.{0} },
    .{ .fname = "/VC1.BIN", .seeds = &.{0} },
    .{ .fname = "/VC2.BIN", .seeds = &.{0} },
    .{ .fname = "/VC3.BIN", .seeds = &.{0} },
    .{ .fname = "/VC4.BIN", .seeds = &.{0} },
    .{ .fname = "/VC5.BIN", .seeds = &.{0} },
    .{ .fname = "/VC6.BIN", .seeds = &.{0} },
    .{ .fname = "/VCD.BIN", .seeds = &.{0} },
    .{ .fname = "/VAC.BIN", .seeds = &.{ 0, 16 } },
    .{ .fname = "/VAD.BIN", .seeds = &.{0} },
    .{ .fname = "/VZ2.BIN", .seeds = &.{0} },
    .{ .fname = "/VZ3.BIN", .seeds = &.{0} },
    .{ .fname = "/VA4B.BIN", .seeds = &.{0} },
    .{ .fname = "/VA9.BIN", .seeds = &.{ 0, 1 } },
    .{ .fname = "/VB4.BIN", .seeds = &.{0} },
    .{ .fname = "/VB5A1.BIN", .seeds = &.{0} },
    // VB5A1's banquet enters room 4 through an inter-area warp.
    .{ .fname = "/VB5A2.BIN", .seeds = &.{0}, .scripted_seeds = &.{4} },
    .{ .fname = "/VB5AB.BIN", .seeds = &.{0} },
    .{ .fname = "/VB5AG.BIN", .seeds = &.{0} },
    .{ .fname = "/VB5B1.BIN", .seeds = &.{ 0, 9 } },
    .{ .fname = "/VB5B2.BIN", .seeds = &.{0} },
    .{ .fname = "/VB5B3.BIN", .seeds = &.{ 0, 4 } },
    .{ .fname = "/VB5B4.BIN", .seeds = &.{0} },
    .{ .fname = "/VB5BA.BIN", .seeds = &.{0} },
    .{ .fname = "/VB5BB.BIN", .seeds = &.{0} },
    .{ .fname = "/VB5BG.BIN", .seeds = &.{0} },
    .{ .fname = "/VB5C1.BIN", .seeds = &.{0} },
    .{ .fname = "/VB5C2.BIN", .seeds = &.{0} },
    .{ .fname = "/VB5C3.BIN", .seeds = &.{0} },
    .{ .fname = "/VB5C4.BIN", .seeds = &.{0} },
    .{ .fname = "/VB5CA.BIN", .seeds = &.{0} },
    .{ .fname = "/VB5CB.BIN", .seeds = &.{0} },
    .{ .fname = "/VB5CC.BIN", .seeds = &.{ 0, 3 } },
    .{ .fname = "/VB5CG.BIN", .seeds = &.{0} },
    .{ .fname = "/VB5I0.BIN", .seeds = &.{ 0, 4, 5 } },
    .{ .fname = "/VB5I2.BIN", .seeds = &.{0} },
    .{ .fname = "/VB5I3.BIN", .seeds = &.{0} },
    .{ .fname = "/VB5I4.BIN", .seeds = &.{0} },
    .{ .fname = "/VB7.BIN", .seeds = &.{ 2, 3, 4, 5 } },
    .{ .fname = "/VB7A.BIN", .seeds = &.{0} },
    .{ .fname = "/VB9.BIN", .seeds = &.{0} },
    .{ .fname = "/VD1.BIN", .seeds = &.{0} },
    .{ .fname = "/VD2.BIN", .seeds = &.{0} },
    .{ .fname = "/VD3.BIN", .seeds = &.{0} },
    .{ .fname = "/VD4.BIN", .seeds = &.{0} },
    .{ .fname = "/VD5.BIN", .seeds = &.{0} },
    .{ .fname = "/VD6.BIN", .seeds = &.{0} },
    .{ .fname = "/VD7.BIN", .seeds = &.{0} },
    .{ .fname = "/VE1.BIN", .seeds = &.{0} },
    .{ .fname = "/VE2.BIN", .seeds = &.{0} },
    .{ .fname = "/VE3.BIN", .seeds = &.{0} },
    .{ .fname = "/VE4.BIN", .seeds = &.{0} },
    .{ .fname = "/VE5.BIN", .seeds = &.{0} },
    .{ .fname = "/VE6.BIN", .seeds = &.{0} },
    .{ .fname = "/VF1.BIN", .seeds = &.{0} },
    .{ .fname = "/VF2.BIN", .seeds = &.{0} },
    .{ .fname = "/VF3.BIN", .seeds = &.{0} },
    .{ .fname = "/VF4.BIN", .seeds = &.{ 0, 1 } },
    .{ .fname = "/VG1.BIN", .seeds = &.{0} },
    .{ .fname = "/VG2.BIN", .seeds = &.{ 0, 1, 2, 3, 4, 5, 6 } },
    .{ .fname = "/VG3.BIN", .seeds = &.{0} },
    .{ .fname = "/VH1.BIN", .seeds = &.{0} },
    .{ .fname = "/VH2.BIN", .seeds = &.{0} },
    .{ .fname = "/VI1.BIN", .seeds = &.{0} },
    .{ .fname = "/VI2.BIN", .seeds = &.{0} },
    .{ .fname = "/VS1.BIN", .seeds = &.{ 0, 1 } },
    .{ .fname = "/VS2.BIN", .seeds = &.{0} },
    .{ .fname = "/VZ1.BIN", .seeds = &.{0} },
    .{ .fname = "/VZ5.BIN", .seeds = &.{0} },
};

pub const RoomMusicInput = struct {
    /// Room IDs in discovery order, e.g. "va2_room_0".
    room: []const u8,
    /// Optional observed music selector bytes (opcode 0x41 operands in streams 0/2)
    /// supplied by the room/event compiler.
    music_selectors: []const u8 = &.{},
};

pub const RoomMusicInputPacket = struct {
    schema: []const u8, // "suikoden-room-music-input/1"
    rooms: []const RoomMusicInput,
};

pub fn freeRoomMusicInput(allocator: std.mem.Allocator, inputs: []const RoomMusicInput) void {
    for (inputs) |input| {
        allocator.free(input.room);
        allocator.free(input.music_selectors);
    }
    allocator.free(inputs);
}

pub const Error = error{
    SourceShort,
    PointerOutsideSource,
    CatalogRowMissing,
    CatalogRowAmbiguous,
    ValueKindUnsupported,
    InvalidRoomDimensions,
    UnknownOpcodeLayout,
    InvalidSwitchTable,
    InvalidRoomMusicInput,
    InvalidRoomMusicInputSchema,
    InvalidRoomId,
    InvalidMusicSelector,
    PlaylistSourceChanged,
    OutOfMemory,
};

// --- event opcode stream (event_script_decode.py) ------------------------

pub const EventRow = struct {
    pc: usize,
    op: u8,
    operands: []const u8,
    null_table: bool,
    unknown_layout: bool,
};

fn warpOperandCount(format: u8) u32 {
    return switch (format) {
        0xFF => 1,
        0xFE => 3,
        0xFD, 0xFC => 5,
        0xFB => 4,
        0xFA => 6,
        else => 3,
    };
}

/// Destination of opcode 03. Field landing coordinates are in half-cells.
pub const FieldTransfer = union(enum) {
    world,
    room: struct {
        area: union(enum) { local, point: struct { region: ?u8, index: u8 }, castle: u8 },
        number: u8,
        x: u8,
        y: u8,
    },

    pub fn decode(args: []const u8) !FieldTransfer {
        if (args.len == 0 or args.len != warpOperandCount(args[0])) return error.TruncatedFieldInstruction;
        return switch (args[0]) {
            0xFF, 0xFE, 0xFB => .world,
            0xFA => .{ .room = .{ .area = .{ .point = .{ .region = args[1], .index = args[2] } }, .number = args[3], .x = args[4], .y = args[5] } },
            0xFC => .{ .room = .{ .area = .{ .point = .{ .region = null, .index = args[1] } }, .number = args[2], .x = args[3], .y = args[4] } },
            0xFD => .{ .room = .{ .area = .{ .castle = args[1] }, .number = args[2], .x = args[3], .y = args[4] } },
            else => .{ .room = .{ .area = .local, .number = args[0], .x = args[1], .y = args[2] } },
        };
    }
};

/// Fixed operand counts (`OPERAND_BYTES`); cond ops resolve through
/// `condLayout`, 0x32 scans pairs, absent ops are unknown.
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

fn isCondOp(op: u8) bool {
    return switch (op) {
        0x04, 0x06, 0x07, 0x0D, 0x0F, 0x15, 0x1F, 0x20, 0x22, 0x2F, 0x34, 0x3B, 0x40, 0x45, 0x47, 0x49, 0x4B, 0x4C, 0x4D, 0x4F, 0x50 => true,
        else => false,
    };
}

/// `COND_LAYOUT` resolvers; returns the total operand byte count or null
/// when the layout is unknowable from the prefix.
fn condLayout(op: u8, data: []const u8, pc: usize) ?u32 {
    const prefix: usize = switch (op) {
        0x04 => 2,
        0x07 => 2,
        else => 1,
    };
    var width = prefix;
    if (op == 0x4C and pc + 2 < data.len and data[pc + 1] == 0) width = 2;
    if (pc + 1 + width > data.len) return null;
    const b = data[pc + 1 ..][0..width];
    switch (op) {
        0x04 => return if (b[1] == 0xFF) 3 else 2,
        0x06 => return 1 + 3 * @as(u32, b[0]),
        0x07 => return if (b[1] == 4) 5 else if (b[1] < 4) @as(u32, 3) else 2,
        0x0D => return 1 + @as(u32, b[0]),
        0x0F => return if (b[0] == 0xFF) @as(u32, 2) else 1,
        0x15 => return @max(1, @as(u32, b[0])),
        0x1F => return if (b[0] == 0xFF) @as(u32, 2) else 1,
        0x20 => return if (b[0] == 0xFC or b[0] == 0xFE) @as(u32, 2) else 1,
        0x22 => return if (b[0] == 2) @as(u32, 2) else 1,
        0x2F => return if (b[0] & 0x3F == 0) null else @as(u32, b[0] & 0x3F),
        0x34 => return if (b[0] == 0xFF) @as(u32, 1) else 1 + 4 * @as(u32, b[0]),
        0x3B => return 1 + @as(u32, b[0]),
        0x40 => return if (b[0] == 0xFE) @as(u32, 4) else if (b[0] == 0xFD) @as(u32, 2) else 1,
        0x45 => return if (b[0] == 0xFF) @as(u32, 2) else 1,
        0x47 => return if (b[0] == 0xFF) @as(u32, 2) else 1,
        0x49 => return if (b[0] == 0xFD) @as(u32, 2) else 1,
        0x4B => return if (b[0] <= 2) @as(u32, 3) else 2,
        0x4C => return if (b[0] == 0)
            (if (b[1] == 0) @as(u32, 3) else 2)
        else if (b[0] == 1 or b[0] == 2)
            @as(u32, 2)
        else if (b[0] == 3)
            @as(u32, 4)
        else
            1,
        0x4D => return if (b[0] == 3) @as(u32, 3) else 2,
        0x4F => return if (b[0] == 1) @as(u32, 1) else 3,
        0x50 => return if (b[0] <= 2) @as(u32, 2) else 1,
        else => return null,
    }
}

/// `_resolve_count`.
fn resolveCount(data: []const u8, pc: usize) ?u32 {
    const op = data[pc];
    if (op == 0x32) {
        // Skips byte pairs after its selector until an aligned 0x05.
        var p: usize = pc + 2;
        while (p < data.len) : (p += 2) {
            if (data[p] == 5) return @intCast(p - pc);
        }
        return null;
    }
    if (isCondOp(op)) return condLayout(op, data, pc);
    return fixedOperand(op);
}

fn fieldOperandCount(data: []const u8, pc: usize) ?usize {
    return switch (data[pc]) {
        0x03 => if (pc + 1 < data.len) warpOperandCount(data[pc + 1]) else null,
        0x27, 0x28, 0xF0, 0xF8...0xFF => 0,
        else => @intCast(resolveCount(data, pc) orelse return null),
    };
}

/// Linear source listing. Keep the last partial or unknown row for diagnostics.
pub fn decodeStream(allocator: std.mem.Allocator, data: []const u8, start: usize, max_insns: usize) ![]EventRow {
    var out: std.ArrayList(EventRow) = .empty;
    errdefer out.deinit(allocator);
    var pc: usize = start;
    while (pc < data.len and out.items.len < max_insns) {
        const op = data[pc];
        const tail = data[pc + 1 ..];
        const count = fieldOperandCount(data, pc);
        const available = @min(count orelse 0, tail.len);
        try out.append(allocator, .{
            .pc = pc,
            .op = op,
            .operands = tail[0..available],
            .null_table = op == 0x27 or op == 0x28,
            .unknown_layout = count == null and op != 0x03,
        });
        if (count == null or count.? > available) break;
        pc += 1 + available;
    }
    return out.toOwnedSlice(allocator);
}

/// `switch_2f_targets`: raw byte-label branches including the default arm.
fn switch2fTargets(allocator: std.mem.Allocator, data: []const u8, pc: usize) ![]usize {
    if (pc + 1 >= data.len or data[pc] != 0x2F) return error.InvalidSwitchTable;
    const selector = data[pc + 1];
    const count: usize = selector & 0x3F;
    const base = pc + 1 + count;
    if (count == 0 or base >= data.len) return error.InvalidSwitchTable;
    var targets: std.ArrayList(usize) = .empty;
    errdefer targets.deinit(allocator);
    try targets.append(allocator, base);
    for (data[pc + 2 .. base]) |label| {
        var found: ?usize = null;
        var scan: usize = base + 1;
        while (scan < data.len) : (scan += 1) {
            if (data[scan] == label) {
                found = scan;
                break;
            }
        }
        try targets.append(allocator, found orelse return error.InvalidSwitchTable);
    }
    return targets.toOwnedSlice(allocator);
}

pub const FieldInstruction = struct {
    row: EventRow,
    end: usize,
    callback: ?FieldCallback = null,
    /// Recognized callback and two-way switch, recorded on the switch instruction.
    binary_query: BinaryQuery = .none,
    /// Ordered switch arms (default first) or the single next PC.
    successors: []const usize,

    pub fn hasSwitchArms(self: FieldInstruction, arms: usize) bool {
        return self.row.op == 0x2F and self.row.operands.len != 0 and self.row.operands[0] == arms and
            self.successors.len == arms and arms != 0 and self.successors[0] == self.end;
    }
};

pub const FieldCallback = enum { currency, story_mask, party_count, dice_setup, dice_wait, alternate_dice_setup, alternate_dice_wait, cursor_only, castle_tier, toran_cast, party_member, party_full, recruit_dead, actor_side };

pub const BinaryQuery = union(enum) {
    none,
    currency: u8, // Balance threshold in hundreds of bits.
    story_mask: struct { index: u8, mask: u8 },

    pub fn recognize(call: FieldInstruction, branch: FieldInstruction) BinaryQuery {
        if (call.end != branch.row.pc or !branch.hasSwitchArms(2)) return .none;
        const args = call.row.operands;
        return switch (call.callback orelse return .none) {
            .currency => if (args.len == 2 and args[1] != 0) .{ .currency = args[1] } else .none,
            .story_mask => if (args.len == 3 and args[2] != 0) .{ .story_mask = .{ .index = args[1], .mask = args[2] } } else .none,
            else => .none,
        };
    }
};

pub const FieldGraph = struct {
    instructions: []FieldInstruction,

    pub fn deinit(self: FieldGraph, allocator: std.mem.Allocator) void {
        for (self.instructions) |instruction| allocator.free(instruction.successors);
        allocator.free(self.instructions);
    }
};

fn appendFieldSuccessors(allocator: std.mem.Allocator, data: []const u8, row: EventRow, end: usize, successors: *std.ArrayList(usize)) !void {
    const pc = row.pc;
    switch (row.op) {
        0x14 => try successors.append(allocator, pc + 1 + @as(usize, row.operands[0])),
        0x23 => {
            if (row.operands[0] > pc + 1) return error.FieldBranchOutsideSource;
            try successors.append(allocator, pc + 1 - @as(usize, row.operands[0]));
        },
        0x15 => {
            const base = pc + @as(usize, row.operands[0]);
            try successors.append(allocator, base + 1);
            for (row.operands[1..]) |delta| try successors.append(allocator, base + delta);
        },
        0x2F => {
            const targets = try switch2fTargets(allocator, data, pc);
            defer allocator.free(targets);
            try successors.appendSlice(allocator, targets);
        },
        0x2D => {
            const label = std.mem.lastIndexOfScalar(u8, data[0 .. pc + 1], row.operands[0]) orelse return error.InvalidSwitchTable;
            try successors.append(allocator, label + 1);
        },
        0x2E => {
            const label = std.mem.indexOfScalarPos(u8, data, end, row.operands[0]) orelse return error.InvalidSwitchTable;
            try successors.append(allocator, label + 1);
        },
        else => try successors.append(allocator, end),
    }
}

/// Compiling a callback requires its effect. A source trace can also follow a
/// native handler whose cursor advance alone has been verified.
fn readFieldInstruction(data: []const u8, pc: usize, purpose: enum { compile, trace }) !FieldInstruction {
    if (pc >= data.len) return error.FieldBranchOutsideSource;
    const op = data[pc];
    const tail = data[pc + 1 ..];
    var callback: ?FieldCallback = null;
    const count: usize = switch (op) {
        0x3D => blk: {
            if (resolveFieldCallback(data, pc)) |known| {
                callback = known.kind;
                break :blk known.operands.len;
            }
            if (purpose == .trace) {
                if (sourceOnlyCallbackSpan(data, pc)) |span| break :blk span;
            }
            return error.UnresolvedFieldCallback;
        },
        0x27, 0x28 => return error.UnsupportedFieldInstruction,
        else => fieldOperandCount(data, pc) orelse
            return if (op == 0x03) error.TruncatedFieldInstruction else error.UnsupportedFieldInstruction,
    };
    if (count > tail.len) return error.TruncatedFieldInstruction;
    const args = tail[0..count];
    if (op == 0x15 and args[0] == 0) return error.InvalidSwitchTable;
    return .{
        .row = .{ .pc = pc, .op = op, .operands = args, .unknown_layout = false, .null_table = false },
        .end = pc + 1 + count,
        .callback = callback,
        .successors = &.{},
    };
}

/// A transfer or end stops this entry. Other instructions enqueue their successors.
pub fn traceFieldExit(allocator: std.mem.Allocator, data: []const u8, pc: usize, pending: *std.ArrayList(usize)) !?[]const u8 {
    const row = try traceFieldRow(allocator, data, pc, pending);
    return if (row.op == 0x03) row.operands else null;
}

pub fn traceFieldRow(allocator: std.mem.Allocator, data: []const u8, pc: usize, pending: *std.ArrayList(usize)) !EventRow {
    const instruction = try readFieldInstruction(data, pc, .trace);
    switch (instruction.row.op) {
        0x03, 0xFD => {},
        else => try appendFieldSuccessors(allocator, data, instruction.row, instruction.end, pending),
    }
    return instruction.row;
}

fn callbackTarget(data: []const u8, pc: usize) ?usize {
    if (pc >= data.len or data.len - pc < 2) return null;
    const root = callbackPointer(data, 0) orelse return null;
    const imports = callbackPointer(data, root + 16) orelse return null;
    return callbackPointer(data, imports + 4 * (10 + @as(usize, data[pc + 1])));
}

test "original room destination scan follows both switch arms and stops at each transfer" {
    const allocator = std.testing.allocator;
    const bytes = [_]u8{ 0x15, 2, 5, 3, 1, 24, 76, 3, 2, 40, 32, 0xFD };
    var pending: std.ArrayList(usize) = .empty;
    defer pending.deinit(allocator);
    try std.testing.expect(try traceFieldExit(allocator, &bytes, 0, &pending) == null);
    try std.testing.expectEqualSlices(usize, &.{ 3, 7 }, pending.items);
    try std.testing.expectEqualSlices(u8, &.{ 1, 24, 76 }, (try traceFieldExit(allocator, &bytes, 3, &pending)).?);
    try std.testing.expectEqualSlices(u8, &.{ 2, 40, 32 }, (try traceFieldExit(allocator, &bytes, 7, &pending)).?);
    try std.testing.expect(try traceFieldExit(allocator, &bytes, 11, &pending) == null);
    try std.testing.expectEqual(@as(usize, 2), pending.items.len);
    try std.testing.expectError(error.TruncatedFieldInstruction, traceFieldExit(allocator, &.{ 3, 0xFC, 9 }, 0, &pending));
    try std.testing.expectError(error.InvalidSwitchTable, traceFieldExit(allocator, &.{ 0x15, 0 }, 0, &pending));
    try std.testing.expectError(error.UnresolvedFieldCallback, traceFieldExit(allocator, &.{ 0x3D, 5 }, 0, &pending));
}

fn sourceOnlyCallbackSpan(data: []const u8, pc: usize) ?usize {
    const target = callbackTarget(data, pc) orelse return null;
    // VD3 and VE6 relocate the same two-argument handler differently.
    if (target == 0x2158 and data.len >= 0x21F0) {
        const actual = identity.sha256Hex(data[target..0x21F0]);
        if (std.mem.eql(u8, &actual, "2fda691507df11ef921c4b81f68ee7feb77c1b0b65bc4e1ebfa08b8841a16526") or
            std.mem.eql(u8, &actual, "ec292259d6334612bed20415a45d0e60dc8d24cec6e0d99254232fe97c2b9999")) return 3;
        return null;
    }
    // The two developed docks' native queries each advance one byte.
    const end: usize, const hash: []const u8 = switch (target) {
        0x1080 => .{ 0x120C, "71e9c62e80b5ed9078353c9757d82494ab43182a38f8730d4d4c7bb7cc391fb2" },
        0xBC4 => .{ 0xD50, "9387fc74f9dcdc461e051f68758c9363b275e422fef6d443b2508150fcaa21dd" },
        else => return null,
    };
    if (end > data.len or !std.mem.eql(u8, &identity.sha256Hex(data[target..end]), hash)) return null;
    return 2;
}

// Match the resolved, hashed routine, not the import selector. Counts
// include that selector. Cursor-only contracts establish the next byte
// after completion, not that the effect can be skipped or replayed.
fn resolveFieldCallback(data: []const u8, pc: usize) ?struct { kind: FieldCallback, operands: []const u8 } {
    const target = callbackTarget(data, pc) orelse return null;
    if (hydraCallbackSpan(data, pc, target)) |span| return .{ .kind = .cursor_only, .operands = data[pc + 1 ..][0..span] };
    if (castCallbackSpan(data, pc, target)) |span| {
        const operands = data[pc + 1 ..][0..span];
        const council = operands.len == 7 and std.mem.eql(u8, operands[1..4], &.{ 40, 26, 1 }) and
            std.mem.eql(u8, operands[5..], &.{ 1, 0 });
        return .{ .kind = if (council) .toran_cast else .cursor_only, .operands = operands };
    }
    const kind: FieldCallback, const count: usize, const end: usize, const digest: []const u8 = switch (target) {
        0x188 => .{ .cursor_only, 4, 0xAA0, "edee8b240558354883a8d92563ae92f56d8be4bcf3af15e3116618b7ed06b867" },
        0x270 => .{ .party_count, 2, 0x314, "a16f1584bea11bda9a5badd9e72fd3dc9dbb0322331545b277df9eb218cc71c1" },
        0x2A8 => .{ .party_count, 2, 0x34C, "804517bd716e0b754f156cb1ff2cbd2fc1b09bce8150cd60566cc7372152133e" },
        0x2E8 => .{ .party_count, 2, 0x38C, "781486f6b5466d4eaaeca5d0de1c30650c44c6e27e2b248befaf826935814f7b" },
        0x314 => .{ .currency, 2, 0x394, "905b24769c3165d92eecb2a38ff4a12e818ecf0e292a8a90113fa438f3897bda" },
        0x31C => .{ .party_full, 2, 0x3C0, "c5bc6995c47d9d573251dc42849561972cc8567ff45e846f4e4d3f79d7abc307" },
        0x394 => .{ .party_member, 2, 0x520, "2e1b56943a0fe02668343287b21fd4597fa9ec1eea511b4fefb54a1bf60983a3" },
        0x0BB4 => .{ .party_member, 2, 0x0D40, "7720388ba7f2830c4bb08166f8caa8b1f75e922d274200062c02d81a1382d415" },
        0x4BE0 => .{ .party_member, 2, 0x4D6C, "56adbf0420e763ee3a036db1f7c79bfa97be5a9fe815999c05d5178f01c666ca" },
        0x042C => .{ .party_member, 2, 0x05B8, "9c450c433e1fc26b77e2319da450329a811091d64ecdefcc7f1747964ea6a8f4" },
        0x0A90 => .{ .party_full, 2, 0x0B34, "c34c6fdce5898d60b36b3b894cad8150576b47c882f0d088539fcea4d3f99605" },
        0x4ABC => .{ .party_full, 2, 0x4B60, "fdb9bac8c5b225cd29da15fb9030cd73510ad75d1ad4833bf4b789fb7c427310" },
        0x0308 => .{ .party_full, 2, 0x03AC, "77e0c46aecbd02365f498f8f235e149945d16700bb2414bd21ab47b7161285df" },
        0x40C => .{ .cursor_only, 2, 0x598, "9b0a3e9c3e6ff392d04601824d1e9bf76c2464c96a91d6db7c73c60bb7d59d68" },
        0x3A0 => .{ .currency, 2, 0x420, "16e6c355db0da16c0d6c9fe77313a83f58e641a3810ceb6ba41dc2c39e775afa" },
        // VC6 palette blend, particle effect and intensity ramp rewind to
        // the opcode while active, then resume after their payload bytes.
        // This is a completion-cursor proof, not an effect projection.
        0x49FC => .{ .cursor_only, 5, 0x50AC, "f44035a563d7baeffeaf40d19a7f4d6fa4a0b376d3feeb83b1c2f6377c8d88c2" },
        0x6BC4 => .{ .cursor_only, 4, 0x7570, "c5270731f5f6fced35271b2d3dcf6728e945fbd40ab4176bf6364f652f525984" },
        0x58BC => .{ .cursor_only, 4, 0x5CB0, "1dd6af99350b3f4b456f786f2f0dd46c291e3c4bd4f8d675b111ed4a2ef7329e" },
        0x440 => .{ .party_member, 2, 0x5CC, "34afd93c05d447e9678e7195032850c88d065811f906f84d2b7e507b277d053a" },
        0xD08 => .{ .cursor_only, 5, 0x13B8, "77af2fdadf7b09f77fa40af8be5e9f84b52597fa7a00d4caa29c685ab282ceb9" },
        0xD54 => .{ .cursor_only, 5, 0x1404, "840131d690322aee14453f0e4d395ae73903793607815b98b2b1ba9d0c55382a" },
        0x1420 => .{ .cursor_only, 3, 0x169C, "7d6408bd64d1226f230d6541ef39ae4be72187e742ab8ebc9f2f1607991d3583" },
        0x1404 => .{ .cursor_only, 3, 0x1680, "438c86a372cc5e9f671ea73292cb34a1e75aa3b83d636e209919f275961f34b8" },
        0x169C => .{ .cursor_only, 1, 0x194C, "1173c9c5a74f40dc1992ff90ce07bd43ee3e6d9f2c9ae6ca80cd320339f3cd9c" },
        0x1680 => .{ .cursor_only, 1, 0x1930, "9e738e6799cbef02bd94238f7a7c6aa8e42e7377cae5e19793612d5db6a61aa5" },
        0x1614 => .{ .cursor_only, 1, 0x18C4, "3318e3c7f6bdd2ee4efe938bf953fcf61c1ea3a2f9cbf3cce391a63a773848be" },
        0x1994 => .{ .cursor_only, 4, 0x1A94, "9e60c8abd8e1ddbb9828cdb7c813e7c2811656250f8684b63bf5772d2bfa7265" },
        0x1C14 => .{ .cursor_only, 4, 0x2008, "6387da18a002b68529478cc33d6868786fdbad9025b412e992c706397795e0c2" },
        0x1C08 => .{ .cursor_only, 4, 0x1FFC, "0843d28bf5ab440c972b9059e8029829034757790bd73927dac05e3c65a0c49a" },
        0x1B7C => .{ .cursor_only, 4, 0x1F70, "563e2ede1ad3736f852737a1dd6052389d9294b92bfcf2d8e895650a47deb0cb" },
        0x1BD8 => .{ .cursor_only, 4, 0x1FCC, "d663f71540dd55049a962c2f38de7d4f1c28d874caa542d3596a53cc5ac40ae8" },
        0xA4 => .{ .actor_side, 3, 0x270, "58f7056802e88a7f40a47f8d76a7a808ad678fdf6d85111ec0907a0279f73970" },
        0x19B4 => .{ .cursor_only, 4, 0x1AB4, "e8f5642125cf248d188c97e52c955f06b3b7bf4c809b8e434df4d27e1528b322" },
        0x1AB4 => .{ .cursor_only, 3, 0x1B9C, "5c69d2dac8f7394393b171ed6fbd74a0813e4938d11a429aba5ef64e85ff42e4" },
        0x1B9C => .{ .cursor_only, 4, 0x1F90, "847631c05ab12003818c00026f28a6cc4550e935a390cbad8ff2053d108553ac" },
        0x0CDC => .{ .cursor_only, 5, 0x138C, "3e2a51db798ada1b48f847d8bb60fcc201ae04f884f93f862f8db66ab2e055d7" },
        0x2EA4 => .{ .cursor_only, 4, 0x3850, "79722ef1733e44d296ec5c26d06e6323a1aec5425ec99bf56389424139d35ae5" },
        0x3850 => .{ .cursor_only, 4, 0x5344, "54dc232ffa8edbed98972ca33d998fa53308943579844e0206cac49ce854c750" },
        0x1C30 => .{ .cursor_only, 4, 0x2024, "28a57117d935ef06b067352b4e493006d01b544420c3a7c8b1b92a124ec89d2e" },
        0x1FFC => .{ .story_mask, 3, 0x2094, "0c6e7abdf01d641deccb6c21c9ea9009d6f78655d14504f9a34044fe30d9011e" },
        0x21E4 => .{ .cursor_only, 3, 0x227C, "43ba5dcae8b7137048b4c2b73b95186e7bc6d0ae0c716000e7d80086505d1612" },
        0x2190 => .{ .recruit_dead, 2, 0x2204, "168ad8130830962727032e81683012495e472859013bcbd2675c1e0df7ba44a1" },
        0x2008 => .{ .castle_tier, 1, 0x20A4, "4a58b88b966105ab8d6208a19423ce2a2e01a5afd710616d5caeb89eee700ed6" },
        0x2040 => .{ .castle_tier, 1, 0x20DC, "22103253fc7714e31401cfe951c2250f9255b1c731ef690fe29b57625f3fab71" },
        0x20C0 => .{ .castle_tier, 1, 0x215C, "cb94c8d902871b41386517a73db261027cada9693831d8f2bbe6505effa1c050" },
        0x2258 => .{ .dice_setup, 0, 0x23EC, "9baa95d3aed5ab3f7cc4ce23935d1544124ad41375aafe80b57225c1eafc2810" },
        0x2288 => .{ .cursor_only, 0, 0x241C, "a4b646391910c281058aceb1c9de76d3234cd0362599a94d591ac0e1e4f81cc5" },
        0x241C => .{ .cursor_only, 2, 0x246C, "6a148ffea3c46b569053821218b6f2c9231be141b44f8feeb6409197b3bd0bf2" },
        0x243C => .{ .dice_wait, 1, 0x2498, "f6193b34624d0fcaa4c134d00f074865a0493b497afd093e85b51f87763b8476" },
        0x246C => .{ .cursor_only, 1, 0x24C8, "c9019d935bbeb0ee81d301a6c989de2dc41bb965910ec511ea648a3e916d1fcf" },
        0x24C8 => .{ .cursor_only, 1, 0x2544, "f2522c567906972bfe6d6b6ea494111d88df4fc8ac06a58591e087cde94e1ef8" },
        0x2B20 => .{ .alternate_dice_setup, 0, 0x2CB4, "6c89b86c068a28decda004ab7966b4cf02ec7ef0ae3866df24ea0e3a93da3e2d" },
        0x2D04 => .{ .alternate_dice_wait, 1, 0x2D60, "f5e58611a7337a1713c327b0e265fdccee7c578cef96ec65ba7d3a9a91ad1cd1" },
        0x2F1C => .{ .cursor_only, 3, 0x3EF8, "77a7ac831832e1048f555b0975e8d5402c0486f938d86281fb2df1d8b0788ce9" },
        0x2F30 => .{ .cursor_only, 5, 0x39F0, "f11096333e202918131353c8ea05cd519bea68d38f959c2ec59bfc0257375b9a" },
        0x3070 => .{ .cursor_only, 7, 0x3F24, "77e3ac0e52595c4ad1d23ff92a055f8a74dfea6406baacf894dd8067057c8a98" },
        0x34C8 => .{ .cursor_only, 4, 0x3DE0, "9a239c1d5dfd6536b34b42a205a3ab944bb4d543c716484143d95bf82c5decaa" },
        0x4650 => .{ .cursor_only, 5, 0x5110, "4d82d72777bbb74423795adcdef30d30b06fa5c19f3601839543a82d23ac9718" },
        0x5110 => .{ .cursor_only, 4, 0x5ABC, "ed4f309007dd822b07ee07cd96a3bd1fd7b86bdc0dba6b07c893da12a4632ac2" },
        0x53CC => .{ .cursor_only, 0, 0x6DCC, "a137eb16e7b05c523846149a0b3ea2667bd4c3a5bccc4bf272e460a1d30d641f" },
        0x6DCC => .{ .cursor_only, 4, 0x7778, "c28513621d78014e4faff24fed8c1593249ee20410d09eb96d5781dd7494170c" },
        0x7AE4 => .{ .cursor_only, 7, 0x9CC0, "9beb3e922af3e0cf0037b521623bbc57d00d2e649bc81f6e193dfdec87e851bd" },
        else => return null,
    };
    if (end > data.len) return null;
    const actual = identity.sha256Hex(data[target..end]);
    const variant = switch (target) {
        0x270 => std.mem.eql(u8, &actual, "20491b720f37578281865e3d5ad59c28b7447803140aca5d16d4f789952d4c35") or
            std.mem.eql(u8, &actual, "2bf876b0dde1cf2fc7b393d3e304e82b8ba868a5cf56058fe8276fa3f8078909"),
        0x1C14 => std.mem.eql(u8, &actual, "9b5086fd75ba431c26a95527db7dbcadf9f49916ee0db60891e3cb37716af6b3"),
        0x53CC => std.mem.eql(u8, &actual, "7bb90bdb12fa3c39e0052f1433ad4e237581737537f3501c08212281f326470a"),
        // Two independently verified retry routines share this address.
        0x2F1C => std.mem.eql(u8, &actual, "6158483722b2cca5d82c2949b3e104b3a02dbc99541527529c25fffd9333bf7e"),
        0x7AE4 => std.mem.eql(u8, &actual, "b76f05e8c1738139f659959c1f169865005057bb77dfde7d6fafacec12f494f1"),
        else => false,
    };
    if (!variant and !std.mem.eql(u8, &actual, digest)) return null;
    if (target == 0x34C8 and !std.mem.eql(u8, &identity.sha256Hex(data[0xC4..0xDC]), "75bbf481be98ea0235260bd5c34076a4032499eb17223d10f18300d685f8a259")) return null;
    const span = if (count == 0) blk: {
        if (target == 0x53CC) {
            if (data.len - pc < 3) return null;
            break :blk 3 + @as(usize, @intFromBool(data[pc + 2] == 0xFF));
        }
        if (data.len - pc < 4) return null;
        break :blk 3 + @as(usize, data[pc + 3]);
    } else count;
    if (span >= data.len - pc) return null;
    const operands = data[pc + 1 ..][0..span];
    return .{ .kind = if (kind == .party_full and operands[1] != 5) .party_count else kind, .operands = operands };
}

// Duration, phase, count and then one (actor, mode, amount) triple per
// accumulator. This decodes the completion cursor only.
fn castCallbackSpan(data: []const u8, pc: usize, target: usize) ?usize {
    const end: usize, const digest: []const u8 = switch (target) {
        0x540 => .{ 0xC48, "1b481bebb77d780bf0e936d8056a3014992f9f54104c1c8a5c6647d2d28f36e4" },
        0x54C => .{ 0xC54, "7ee0d133ed3a05f7cdafef71a9f6b231eed0d2d8b2529ae562d468070f08393b" },
        0x5B8 => .{ 0xCC0, "02b1924d1d4237f33ecbc86e19bde2a0eb5817206cf08813755370eb2a37f798" },
        0xD40 => .{ 0x1448, "249472cfda219e27d41bce6d9bb37703e7d84f870e0d25b35aa316d677a15acc" },
        0x4D6C => .{ 0x5474, "1fc0bdac36a9c75d735f65c5289b319038dc99018ee8223f036bf0c5167b1cdd" },
        else => return null,
    };
    if (end > data.len or data.len - pc < 5 or data[pc + 4] > 6) return null;
    const actual = identity.sha256Hex(data[target..end]);
    if (!std.mem.eql(u8, &actual, digest) and !(target == 0x5B8 and std.mem.eql(u8, &actual, "f4f823fe75886464595c5beb89a3c4d185ac0f5f7569572b5e113c6599e899b6"))) return null;
    const span = 4 + 3 * @as(usize, data[pc + 4]);
    return if (span < data.len - pc) span else null;
}

// Port the Python cursor contracts independently of effect lowering. A
// retry implementation must also match its external phase table.
fn hydraCallbackSpan(data: []const u8, pc: usize, target: usize) ?usize {
    const end: usize, const count: usize, const digest: []const u8 = switch (target) {
        0x426C => .{ 0x491C, 5, "3b77a7430adec57f973a3007bf029122b7d43d66be929f629742fe94980b9607" },
        0x57A0 => .{ 0x5934, 0, "0e33a63dba4ba4e645a4f9e1175989c404819841b8850f7248306319297369a8" },
        0x5934 => .{ 0x5984, 2, "16cc6fd7825c65d9fe55a3907080e35f83032337f33e878d50edbd8e14ce6451" },
        0x6434 => .{ 0x7BB4, 3, "164fa50a301ebb7f7969fbc4c646972afd7a05f119e07c9ce8979de302255018" },
        0x7BB4 => .{ 0x8560, 4, "b7fcf35d25311641be415bac23ed99f3ab8058804de765e4e0b0ebb3bf41f7eb" },
        0x9290 => .{ 0xAC90, 0, "6ccca875253cb31c9cfe0be36f790489923665983015fb56672ba50d14c839f5" },
        0xAC90 => .{ 0xC784, 4, "4b8595ae86fc76a5b678b7dc1211906967d6ad38ebeb254458d797a0bd78fc95" },
        0xC818 => .{ 0xCF34, 6, "3c852514de4dd8afd5cd2ebdb3f2fe3948770b70b5141e7da0ed0ba4903513f3" },
        0xCF34 => .{ 0xE5A0, 9, "2710d6b11d01bb654bff2ef81daccf9023ca87a2ef7d7e592e2fbf25c1317f29" },
        else => return null,
    };
    if (end > data.len or !std.mem.eql(u8, &identity.sha256Hex(data[target..end]), digest)) return null;
    const phase: ?struct { usize, usize, []const u8 } = switch (target) {
        0x6434 => .{ 0xF4, 0x10C, "af628a0c1b2f4576a04171016732294db6aafd3dd7903c08d1f195a855058a58" },
        0x9290 => .{ 0x10C, 0x124, "2998f18c56b2b9054f41494fc28cc35c972cb59dcb8499ed9e746624d043ea85" },
        0xAC90 => .{ 0x124, 0x144, "a3fb511f51eff2030040f77148987895bc200319c26bae633ba6609d6dfaab6e" },
        0xCF34 => .{ 0x17C, 0x190, "bd1c581c033f44f401380d90e90c81cd160b7cf415ea401c3571b2d6a4c9242d" },
        else => null,
    };
    if (phase) |table| {
        if (!std.mem.eql(u8, &identity.sha256Hex(data[table[0]..table[1]]), table[2])) return null;
    }
    const span: usize = if (target == 0x57A0) blk: {
        if (data.len - pc < 4) return null;
        break :blk 3 + @as(usize, data[pc + 3]);
    } else if (target == 0x9290) blk: {
        if (data.len - pc < 3) return null;
        break :blk 3 + @as(usize, @intFromBool(data[pc + 2] == 0xFF));
    } else count;
    return if (span < data.len - pc) span else null;
}

fn callbackPointer(data: []const u8, offset: usize) ?usize {
    if (offset > data.len or data.len - offset < 4) return null;
    const address = std.mem.readInt(u32, data[offset..][0..4], .little);
    if (address < 0x80010000 or address - 0x80010000 >= data.len) return null;
    return address - 0x80010000;
}

/// Reachability phase of Python `compile_program`. Command projection is a
/// separate pass over source order, so converging arms and loops keep one PC
/// identity. An unresolved callback or bad instruction is not a no-op.
pub fn fieldGraph(allocator: std.mem.Allocator, data: []const u8, start_pc: usize, max_instructions: usize) !FieldGraph {
    return fieldGraphLocated(allocator, data, start_pc, max_instructions, null);
}

// The established packet keeps the palace flight handoff but not the
// unqualified continuation in the following staging bytes.
pub fn palaceFlightProjection(data: []const u8, start: usize, pc: usize) bool {
    if (pc < start or pc - start != 0x35 or pc >= data.len) return false;
    return std.mem.startsWith(u8, data[start..], &.{ 0x17, 4, 0x12, 1, 19, 0x1C, 1, 2, 0x4C, 2, 0x18, 0x46 }) and
        std.mem.startsWith(u8, data[pc..], &.{ 3, 0xFC, 3, 0, 23, 0, 0, 7, 0x80, 1, 138, 7, 0x80, 2, 2 });
}

/// In the night inn, the first tea event asks the loader to re-enter the
/// same room at an off-map coordinate. The field packet folds the resulting
/// initializer and continuation into one program rather than loading a room
/// at the sentinel coordinate.
pub fn saradyTeaContinuation(data: []const u8, start: usize, pc: usize) ?usize {
    if (start != 0x22A90 or pc != 0x22BFC or data.len < 0x22C3F) return null;
    if (!std.mem.startsWith(u8, data[start..], &.{ 0x32, 4, 2, 17, 1, 3, 5, 0x33, 0x0A, 5 }) or
        !std.mem.eql(u8, data[pc - 3 .. pc + 5], &.{ 0x24, 0x0A, 20, 3, 10, 255, 28, 0xFD }) or
        !std.mem.eql(u8, data[0x22A04..0x22A0E], &.{ 0x0B, 255, 255, 0x0C, 28, 28, 8, 8, 8, 6 }) or
        !std.mem.startsWith(u8, data[0x22C30..], &.{ 0x11, 4, 2, 0x0B, 4, 0x12, 0, 78, 0x1C, 0, 0, 0x25 })) return null;
    return 0x22C30;
}

test "Sarady tea continuation requires the off-map guard and adjacent action" {
    const source = try std.testing.allocator.alloc(u8, 0x22C3F);
    defer std.testing.allocator.free(source);
    @memset(source, 0);
    @memcpy(source[0x22A04..][0..10], &[_]u8{ 0x0B, 255, 255, 0x0C, 28, 28, 8, 8, 8, 6 });
    @memcpy(source[0x22A90..][0..10], &[_]u8{ 0x32, 4, 2, 17, 1, 3, 5, 0x33, 0x0A, 5 });
    @memcpy(source[0x22BF9..][0..8], &[_]u8{ 0x24, 0x0A, 20, 3, 10, 255, 28, 0xFD });
    @memcpy(source[0x22C30..][0..12], &[_]u8{ 0x11, 4, 2, 0x0B, 4, 0x12, 0, 78, 0x1C, 0, 0, 0x25 });
    try std.testing.expectEqual(@as(?usize, 0x22C30), saradyTeaContinuation(source, 0x22A90, 0x22BFC));
    try std.testing.expectEqual(@as(?usize, null), saradyTeaContinuation(source, 0x22A91, 0x22BFC));
    try std.testing.expectEqual(@as(?usize, null), saradyTeaContinuation(source, 0x22A90, 0x22BFB));
    try std.testing.expectEqual(@as(?usize, null), saradyTeaContinuation(source[0..0x22C3E], 0x22A90, 0x22BFC));
    source[0x22A0C] = 64;
    try std.testing.expectEqual(@as(?usize, null), saradyTeaContinuation(source, 0x22A90, 0x22BFC));
}

test "palace flight projection requires its exact continuation boundary" {
    var source: [0x35 + 15]u8 = @splat(0);
    const entry = [_]u8{ 0x17, 4, 0x12, 1, 19, 0x1C, 1, 2, 0x4C, 2, 0x18, 0x46 };
    const exit = [_]u8{ 3, 0xFC, 3, 0, 23, 0, 0, 7, 0x80, 1, 138, 7, 0x80, 2, 2 };
    @memcpy(source[0..entry.len], &entry);
    @memcpy(source[0x35..], &exit);
    try std.testing.expect(palaceFlightProjection(&source, 0, 0x35));
    try std.testing.expect(!palaceFlightProjection(&source, 0, 0x36));
    try std.testing.expect(!palaceFlightProjection(source[0 .. source.len - 1], 0, 0x35));
    source[0x35 + 6] = 0xFD;
    try std.testing.expect(!palaceFlightProjection(&source, 0, 0x35));
}

/// On rejection, records the instruction being decoded (or the overlapping target).
pub fn fieldGraphLocated(allocator: std.mem.Allocator, data: []const u8, start_pc: usize, max_instructions: usize, failure_pc: ?*usize) !FieldGraph {
    var pending: std.ArrayList(usize) = .empty;
    defer pending.deinit(allocator);
    var seen = std.AutoHashMap(usize, void).init(allocator);
    defer seen.deinit();
    var instructions: std.ArrayList(FieldInstruction) = .empty;
    errdefer {
        for (instructions.items) |instruction| allocator.free(instruction.successors);
        instructions.deinit(allocator);
    }
    try pending.append(allocator, start_pc);
    var head: usize = 0;
    while (head < pending.items.len) : (head += 1) {
        const pc = pending.items[head];
        if (failure_pc) |location| location.* = pc;
        if (pc >= data.len) return error.FieldBranchOutsideSource;
        if ((try seen.getOrPut(pc)).found_existing) continue;
        if (instructions.items.len == max_instructions) return error.FieldInstructionLimit;
        var instruction = try readFieldInstruction(data, pc, .compile);
        const row = instruction.row;
        const end = instruction.end;
        var successors: std.ArrayList(usize) = .empty;
        defer successors.deinit(allocator);
        switch (row.op) {
            0xFD => {},
            0x03 => if (saradyTeaContinuation(data, start_pc, pc)) |continuation| {
                try successors.append(allocator, continuation);
            } else if (row.operands[0] == 0xFC and !palaceFlightProjection(data, start_pc, pc)) {
                try successors.append(allocator, end);
            },
            else => try appendFieldSuccessors(allocator, data, row, end, &successors),
        }
        try pending.appendSlice(allocator, successors.items);
        const edges = try successors.toOwnedSlice(allocator);
        errdefer allocator.free(edges);
        instruction.successors = edges;
        try instructions.append(allocator, instruction);
    }
    std.mem.sort(FieldInstruction, instructions.items, {}, struct {
        fn lessThan(_: void, a: FieldInstruction, b: FieldInstruction) bool {
            return a.row.pc < b.row.pc;
        }
    }.lessThan);
    for (instructions.items[0 .. instructions.items.len - 1], instructions.items[1..]) |a, *b| {
        if (a.end > b.row.pc) {
            // Teien's shared gate menu enters the FB byte of its Region J
            // warp as a label on the decline arm. Keep both interpretations
            // for this exact source span; all other overlaps still fail.
            if (start_pc == 0x45D18 and a.row.pc == start_pc + 23 and b.row.pc == a.row.pc + 1 and
                std.mem.startsWith(u8, data[start_pc..], &.{
                    0x17, 0x80, 0x12, 1,    8,    0x1C, 1,    1, 3,  0x1C, 1,    1,    4, 5, 0, 2, 1, 0x18,
                    0x2F, 0x82, 0xFB, 0x42, 0x0C, 3,    0xFB, 9, 46, 95,   0xFB, 0xFD,
                })) continue;
            if (failure_pc) |location| location.* = b.row.pc;
            return error.OverlappingFieldInstructions;
        }
        if (b.row.op == 0x2F) b.binary_query = BinaryQuery.recognize(a, b.*);
    }
    return .{ .instructions = try instructions.toOwnedSlice(allocator) };
}

// --- area overlay walking (area_scene.py) ---------------------------------

fn readU16At(data: []const u8, offset: usize) !u16 {
    if (offset + 2 > data.len) return error.SourceShort;
    return std.mem.readInt(u16, data[offset..][0..2], .little);
}

fn readU32At(data: []const u8, offset: usize) !u32 {
    if (offset + 4 > data.len) return error.SourceShort;
    return std.mem.readInt(u32, data[offset..][0..4], .little);
}

fn overlayPointer(data: []const u8, offset: usize) !?usize {
    if (offset + 4 > data.len) return error.SourceShort;
    const address = try readU32At(data, offset);
    if (address < 0x80010000) return error.PointerOutsideSource;
    const target: usize = @intCast(address - 0x80010000);
    if (target >= data.len) return null;
    return target;
}

pub fn roomTableOffset(data: []const u8) !?usize {
    const root = (try overlayPointer(data, 0)) orelse return null;
    return overlayPointer(data, root + 8);
}

/// Resolve a room's section header through the sparse section table.
pub fn sectionOffset(data: []const u8, section: u8) !?usize {
    const root = (try overlayPointer(data, 0)) orelse return null;
    const section_table = (try overlayPointer(data, root + 4)) orelse return null;
    return overlayPointer(data, section_table + 4 * @as(usize, section)) catch null;
}

pub const RoomRecord = struct {
    record_off: usize,
    section: u8,
    entity_off: ?usize,
    entity_count: u8,
};

/// `area_scene.room_record`: a record validates on its own merits or is
/// skipped -- section header dimensions and the entity pointer bounds.
pub fn roomRecord(data: []const u8, index: usize) !?RoomRecord {
    const table = (try roomTableOffset(data)) orelse return null;
    const off = table + index * room_record_size;
    if (off + room_record_size > data.len) return null;
    const section = data[off + 5];
    const root = (try overlayPointer(data, 0)) orelse return null;
    const section_table = (try overlayPointer(data, root + 4)) orelse return null;
    const section_offset = overlayPointer(data, section_table + 4 * @as(usize, section)) catch return null;
    const so = section_offset orelse return null;
    if (so + 0x28 > data.len) return null;
    const width = try readU16At(data, so);
    const height = try readU16At(data, so + 2);
    if (!(width > 0 and width <= max_map_dim and height > 0 and height <= max_map_dim)) return null;
    const entity_address = try readU32At(data, off);
    const entity_off = try overlayPointerFromAddress(data, entity_address);
    const count = data[off + 4];
    if (count != 0 and entity_off == null) return null;
    return .{ .record_off = off, .section = section, .entity_off = entity_off, .entity_count = count };
}

fn overlayPointerFromAddress(data: []const u8, address: u32) !?usize {
    // Python's to_file(): out-of-range (including the zero pointer of a
    // zero-entity room) is None, never an error.
    if (address < 0x80010000) return null;
    const target: usize = @intCast(address - 0x80010000);
    if (target >= data.len) return null;
    return target;
}

pub const Entity = struct {
    id: u16,
    flags: u16,
    x_half: u16,
    y_half: u16,
    /// Stream pointers as overlay offsets (null when outside).
    stream_offsets: [3]?usize,

    pub fn constructsActor(self: Entity) bool {
        return self.flags & 0x101 != 0 and self.stream_offsets[0] != null;
    }

    pub fn wanderingResident(self: Entity) bool {
        return self.constructsActor() and self.flags & 4 != 0;
    }

    pub fn animatesAtRest(self: Entity) bool {
        return self.constructsActor() and self.flags & 0x200 != 0;
    }
};

/// `area_scene.entities`: the room's 24-byte records.
pub fn roomEntities(allocator: std.mem.Allocator, data: []const u8, record: RoomRecord) ![]Entity {
    const off = record.entity_off orelse return &.{};
    if (!(record.entity_count > 0 and record.entity_count <= 255)) return &.{};
    var out: std.ArrayList(Entity) = .empty;
    for (0..record.entity_count) |i| {
        const o = off + i * entity_stride;
        if (o + entity_stride > data.len) break;
        var streams: [3]?usize = undefined;
        for (0..3) |slot| {
            streams[slot] = overlayPointerFromAddress(data, try readU32At(data, o + 0x0C + 4 * slot)) catch null;
        }
        try out.append(allocator, .{
            .id = try readU16At(data, o + 6),
            .flags = try readU16At(data, o + 4),
            .x_half = try readU16At(data, o),
            .y_half = try readU16At(data, o + 2),
            .stream_offsets = streams,
        });
    }
    return out.toOwnedSlice(allocator);
}

/// `_bfs_local_warps`: BFS over one entity's local-warp stream.
fn bfsLocalWarps(allocator: std.mem.Allocator, data: []const u8, start_pc: ?usize) ![]u8 {
    if (start_pc == null) return &.{};
    var queue: std.ArrayList(usize) = .empty;
    defer queue.deinit(allocator);
    try queue.append(allocator, start_pc.?);
    var seen = std.AutoHashMap(usize, void).init(allocator);
    defer seen.deinit();
    var dests: std.ArrayList(u8) = .empty;
    errdefer dests.deinit(allocator);
    while (queue.items.len > 0) {
        const pc = queue.orderedRemove(0);
        if (pc >= data.len) continue;
        if ((try seen.getOrPut(pc)).found_existing) continue;
        const rows = try decodeStream(allocator, data, pc, 1);
        if (rows.len == 0) continue;
        const row = rows[0];
        // Match the reference's length semantics even on a truncated
        // final instruction: end is pc + 1 + the declared operand count,
        // not merely the bytes Python's slice happened to return.
        const declared: usize = resolveCount(data, pc) orelse row.operands.len;
        const end = row.pc + 1 + declared;
        if (row.op == 0xFD or row.unknown_layout or row.null_table) continue;
        if (row.op == 0x03) {
            if (row.operands.len == 3 and row.operands[0] < 128) {
                try dests.append(allocator, row.operands[0]);
            }
            if (row.operands.len > 0 and row.operands[0] == 252) {
                try queue.append(allocator, end);
            }
            continue;
        }
        // Control ops index their operands (real data always has them);
        // everything else -- including zero-operand ops -- continues the
        // walk at `end`, exactly like the reference's final else branch.
        switch (row.op) {
            0x14 => if (row.operands.len >= 1) {
                try queue.append(allocator, pc + 1 + @as(usize, row.operands[0]));
            } else {
                try queue.append(allocator, end);
            },
            0x23 => if (row.operands.len >= 1 and row.operands[0] <= pc + 1) {
                // Python allows a negative target here; it is skipped at
                // pop, so guard the unsigned subtraction instead.
                try queue.append(allocator, pc + 1 - @as(usize, row.operands[0]));
            } else {
                try queue.append(allocator, end);
            },
            0x15 => if (row.operands.len >= 1) {
                try queue.append(allocator, pc + @as(usize, row.operands[0]) + 1);
                for (row.operands[1..]) |delta| {
                    try queue.append(allocator, pc + @as(usize, row.operands[0]) + @as(usize, delta));
                }
            } else {
                try queue.append(allocator, end);
            },
            0x2F => {
                const targets = try switch2fTargets(allocator, data, pc);
                defer allocator.free(targets);
                for (targets) |target| try queue.append(allocator, target);
            },
            0x2D => {
                if (std.mem.lastIndexOf(u8, data[0 .. pc + 1], row.operands)) |found| {
                    try queue.append(allocator, found + 1);
                }
            },
            0x2E => {
                if (pc + 2 <= data.len) {
                    if (std.mem.indexOfPos(u8, data, pc + 2, row.operands)) |found| {
                        try queue.append(allocator, found + 1);
                    }
                }
            },
            else => try queue.append(allocator, end),
        }
    }
    return dests.toOwnedSlice(allocator);
}

pub const Output = struct {
    manifest: []const u8,
    /// (relative path, bytes) for every disc-derived and authored track WAV.
    wavs: []WavFile,
};

pub const WavFile = struct { relative_path: []const u8, bytes: []const u8 };

const Catalog = []const catalog_reader.CatalogEntry;

fn parseAreaPrefix(room: []const u8) ?[]const u8 {
    if (room.len == 0) return null;
    const sep = std.mem.indexOf(u8, room, "_room_") orelse return null;
    if (sep == 0) return null;
    if (sep + "_room_".len >= room.len) return null;
    return room[0..sep];
}

fn isExcludedArea(area: []const u8) bool {
    return std.mem.eql(u8, area, "vaa") or std.mem.eql(u8, area, "va1");
}

fn fallbackForRegion(reg: u8) u64 {
    for (region_fallback) |fallback| {
        if (fallback.reg == reg) return fallback.index;
    }
    return 5;
}

/// Parse the narrow room-to-music input packet supplied by the room compiler
/// (`suikoden-room-music-input/1`, ZON or JSON). Validates schema, room IDs,
/// and optional `music_selectors`. Caller frees via `freeRoomMusicInput`.
pub fn parseRoomMusicInput(allocator: std.mem.Allocator, raw_bytes: []const u8) ![]RoomMusicInput {
    const EntryDoc = struct {
        room: []const u8,
        music_selectors: []const i64 = &.{},
    };
    const Doc = struct {
        schema: []const u8,
        rooms: ?[]const EntryDoc = null,
    };

    var parse_arena = std.heap.ArenaAllocator.init(allocator);
    defer parse_arena.deinit();
    const a = parse_arena.allocator();

    const trimmed = std.mem.trim(u8, raw_bytes, " \t\r\n");
    const doc = if (trimmed.len > 0 and trimmed[0] == '.')
        zon.parseFromSliceLeaky(Doc, a, raw_bytes, .{ .ignore_unknown_fields = true }) catch return error.InvalidRoomMusicInput
    else blk: {
        const parsed = std.json.parseFromSlice(std.json.Value, a, raw_bytes, .{}) catch |err| return err;
        const root = switch (parsed.value) {
            .object => |obj| obj,
            else => return error.InvalidRoomMusicInput,
        };
        const schema_val = root.get("schema") orelse return error.InvalidRoomMusicInputSchema;
        const schema = identity.valueString(schema_val) orelse return error.InvalidRoomMusicInputSchema;
        if (!std.mem.eql(u8, schema, room_music_input_schema)) return error.InvalidRoomMusicInputSchema;
        const rooms_val = root.get("rooms") orelse return error.InvalidRoomMusicInput;
        const rooms_arr = switch (rooms_val) {
            .array => |arr| arr.items,
            else => return error.InvalidRoomMusicInput,
        };
        const entries = try a.alloc(EntryDoc, rooms_arr.len);
        for (rooms_arr, entries) |entry_val, *dst| {
            const entry = switch (entry_val) {
                .object => |obj| obj,
                else => return error.InvalidRoomMusicInput,
            };
            const room_val = entry.get("room") orelse return error.InvalidRoomId;
            const room_str = identity.valueString(room_val) orelse return error.InvalidRoomId;
            var sels: std.ArrayList(i64) = .empty;
            if (entry.get("music_selectors")) |sel_val| {
                const sel_arr = switch (sel_val) {
                    .array => |arr| arr.items,
                    else => return error.InvalidMusicSelector,
                };
                for (sel_arr) |item| {
                    const n = switch (item) {
                        .integer => |v| v,
                        else => return error.InvalidMusicSelector,
                    };
                    try sels.append(a, n);
                }
            }
            dst.* = .{ .room = room_str, .music_selectors = try sels.toOwnedSlice(a) };
        }
        break :blk Doc{ .schema = schema, .rooms = entries };
    };

    if (!std.mem.eql(u8, doc.schema, room_music_input_schema)) return error.InvalidRoomMusicInputSchema;
    const doc_rooms = doc.rooms orelse return error.InvalidRoomMusicInput;

    var out: std.ArrayList(RoomMusicInput) = .empty;
    errdefer {
        for (out.items) |item| {
            allocator.free(item.room);
            allocator.free(item.music_selectors);
        }
        out.deinit(allocator);
    }

    for (doc_rooms) |entry| {
        if (parseAreaPrefix(entry.room) == null) return error.InvalidRoomId;
        const selectors = try allocator.alloc(u8, entry.music_selectors.len);
        errdefer allocator.free(selectors);
        for (entry.music_selectors, selectors) |raw, *dst| {
            if (raw < 0 or raw > 255) return error.InvalidMusicSelector;
            dst.* = @intCast(raw);
        }
        const owned_room = try allocator.dupe(u8, entry.room);
        errdefer allocator.free(owned_room);
        try out.append(allocator, .{ .room = owned_room, .music_selectors = selectors });
    }
    return out.toOwnedSlice(allocator);
}

pub const RoomRef = struct { file: []const u8, fname: []const u8, room: u8, id: []const u8, scripted_entry: bool = false };

/// `discover_area_entries`' room census: BFS from the pinned seeds over
/// local warps, per area file.
pub fn discoverAreaRooms(allocator: std.mem.Allocator, image: anytype, io: std.Io, catalog: Catalog) ![]RoomRef {
    var rooms: std.ArrayList(RoomRef) = .empty;
    errdefer rooms.deinit(allocator);
    for (area_descriptors) |descriptor| {
        const row = try catalog_reader.findFileBySuffix(catalog, descriptor.fname);
        const data = try image.extract(io, allocator, row.lba, row.size);
        defer allocator.free(data);
        var seen = std.AutoHashMap(u8, void).init(allocator);
        defer seen.deinit();
        var queue: std.ArrayList(u8) = .empty;
        defer queue.deinit(allocator);
        try queue.appendSlice(allocator, descriptor.seeds);
        try queue.appendSlice(allocator, descriptor.scripted_seeds);
        while (queue.items.len > 0) {
            const room_number = queue.orderedRemove(0);
            if (seen.contains(room_number)) continue;
            const record = (try roomRecord(data, room_number)) orelse continue;
            // Python validates the record before admitting the room to
            // seen; invalid warp targets must not enter the manifest.
            try seen.put(room_number, {});
            const entities = try roomEntities(allocator, data, record);
            defer allocator.free(entities);
            for (entities) |entity| {
                const warps = try bfsLocalWarps(allocator, data, entity.stream_offsets[2]);
                defer allocator.free(warps);
                for (warps) |target| {
                    // Match Python: the room is marked seen when popped,
                    // not when enqueued. Marking here would skip every
                    // non-seed room before its own warp streams are read.
                    if (seen.contains(target)) continue;
                    try queue.append(allocator, target);
                }
            }
        }
        // Prefix: fname minus the leading '/' and trailing '.BIN', lowered.
        const prefix_source = descriptor.fname[1 .. descriptor.fname.len - 4];
        const prefix = try allocator.dupe(u8, prefix_source);
        for (prefix) |*c| c.* = std.ascii.toLower(c.*);
        var sorted_rooms: std.ArrayList(u8) = .empty;
        defer sorted_rooms.deinit(allocator);
        var it = seen.keyIterator();
        while (it.next()) |room_number| try sorted_rooms.append(allocator, room_number.*);
        std.mem.sort(u8, sorted_rooms.items, {}, std.sort.asc(u8));
        for (sorted_rooms.items) |room_number| {
            const id = try std.fmt.allocPrint(allocator, "{s}_room_{d}", .{ prefix, room_number });
            try rooms.append(allocator, .{ .file = row.path, .fname = descriptor.fname, .room = room_number, .id = id, .scripted_entry = std.mem.indexOfScalar(u8, descriptor.scripted_seeds, room_number) != null });
        }
    }
    return rooms.toOwnedSlice(allocator);
}

const AreaCount = struct { bgm: u64, count: u64 };

/// Collect raw music selector bytes (opcode 0x41 operands in entity streams 0
/// and 2) for each discovered room in exact discovery/entity/stream order.
fn collectRoomMusicSelectors(
    allocator: std.mem.Allocator,
    io: std.Io,
    image: anytype,
    catalog: Catalog,
    rooms: []const RoomRef,
) ![]RoomMusicInput {
    var out: std.ArrayList(RoomMusicInput) = .empty;
    errdefer out.deinit(allocator);
    var cache = std.StringHashMap([]const u8).init(allocator);
    defer cache.deinit();

    for (rooms) |ref| {
        const area = parseAreaPrefix(ref.id) orelse return error.InvalidRoomId;
        if (isExcludedArea(area)) {
            try out.append(allocator, .{ .room = ref.id, .music_selectors = &.{} });
            continue;
        }
        const cached = try cache.getOrPut(ref.fname);
        if (!cached.found_existing) {
            const row = try catalog_reader.findFileBySuffix(catalog, ref.fname);
            cached.value_ptr.* = try image.extract(io, allocator, row.lba, row.size);
        }
        const data = cached.value_ptr.*;
        var selectors: std.ArrayList(u8) = .empty;
        errdefer selectors.deinit(allocator);
        if (try roomRecord(data, ref.room)) |record| {
            const entities = try roomEntities(allocator, data, record);
            for (entities) |entity| {
                for ([2]usize{ 0, 2 }) |slot| {
                    const off = entity.stream_offsets[slot] orelse continue;
                    if (off >= data.len) continue;
                    const rows = try decodeStream(allocator, data, off, 10000);
                    for (rows) |row| {
                        if (row.op != 0x41 or row.operands.len == 0) continue;
                        try selectors.append(allocator, row.operands[0]);
                    }
                }
            }
        }
        try out.append(allocator, .{
            .room = ref.id,
            .music_selectors = try selectors.toOwnedSlice(allocator),
        });
    }
    return out.toOwnedSlice(allocator);
}

const RoomAssignment = struct { room: []const u8, track: []const u8 };

const AreaSelection = struct {
    assignments: []RoomAssignment,
    needed_indices: []u64,

    fn deinit(self: AreaSelection, allocator: std.mem.Allocator) void {
        for (self.assignments) |assignment| {
            allocator.free(assignment.room);
            allocator.free(assignment.track);
        }
        allocator.free(self.assignments);
        allocator.free(self.needed_indices);
    }
};

const TrackEntry = struct {
    id: []const u8,
    emit: union(enum) {
        disc: struct { row: audio.Track, source_index: u64, source_path: []const u8 },
        authored: struct {
            path: []const u8,
            title: []const u8,
            sample_rate: u32,
            frames: u64,
            volume: u16,
            sha256: [64]u8,
        },
    },
};

fn roomAssignmentLessThan(_: void, a: RoomAssignment, b: RoomAssignment) bool {
    return std.mem.lessThan(u8, a.room, b.room);
}

fn trackEntryLessThan(_: void, a: TrackEntry, b: TrackEntry) bool {
    return std.mem.lessThan(u8, a.id, b.id);
}

/// A disc-derived track row awaiting manifest emission.
const DiscTrack = struct {
    id: []const u8,
    row: audio.Track,
    source_index: u64,
    source_path: []const u8,
};

/// Resolve area BGM tracks, room-to-track assignments, and `world_<reg>`
/// fallbacks from `RoomMusicInput` and MAIN.EXE's `selector_to_bgm` table.
/// Matches Python's `Counter.most_common(1)` first-seen tie-breaking order.
fn resolveAreaAssignments(
    allocator: std.mem.Allocator,
    selector_to_bgm: []const u64,
    room_inputs: []const RoomMusicInput,
) !AreaSelection {
    var area_rooms: std.StringArrayHashMapUnmanaged(std.ArrayList([]const u8)) = .{};
    defer {
        var it = area_rooms.iterator();
        while (it.next()) |entry| entry.value_ptr.deinit(allocator);
        area_rooms.deinit(allocator);
    }
    var area_counts: std.StringArrayHashMapUnmanaged(std.ArrayList(AreaCount)) = .{};
    defer {
        var it = area_counts.iterator();
        while (it.next()) |entry| entry.value_ptr.deinit(allocator);
        area_counts.deinit(allocator);
    }

    for (room_inputs) |input| {
        const area = parseAreaPrefix(input.room) orelse return error.InvalidRoomId;
        if (isExcludedArea(area)) continue;

        const room_entry = try area_rooms.getOrPut(allocator, area);
        if (!room_entry.found_existing) room_entry.value_ptr.* = .empty;
        try room_entry.value_ptr.append(allocator, input.room);

        for (input.music_selectors) |selector| {
            if (selector >= selector_to_bgm.len) continue;
            const bgm = selector_to_bgm[selector];
            if (bgm == 0) continue;
            const count_entry = try area_counts.getOrPut(allocator, area);
            if (!count_entry.found_existing) count_entry.value_ptr.* = .empty;
            var counted = false;
            for (count_entry.value_ptr.items) |*existing| {
                if (existing.bgm == bgm) {
                    existing.count += 1;
                    counted = true;
                    break;
                }
            }
            if (!counted) {
                try count_entry.value_ptr.append(allocator, .{ .bgm = bgm, .count = 1 });
            }
        }
    }

    var area_names: std.ArrayList([]const u8) = .empty;
    defer area_names.deinit(allocator);
    {
        var area_it = area_rooms.iterator();
        while (area_it.next()) |entry| try area_names.append(allocator, entry.key_ptr.*);
    }
    std.mem.sort([]const u8, area_names.items, {}, struct {
        fn lessThan(_: void, a: []const u8, b: []const u8) bool {
            return std.mem.lessThan(u8, a, b);
        }
    }.lessThan);

    var room_assignments: std.ArrayList(RoomAssignment) = .empty;
    errdefer {
        for (room_assignments.items) |assignment| {
            allocator.free(assignment.room);
            allocator.free(assignment.track);
        }
        room_assignments.deinit(allocator);
    }
    var needed: std.AutoArrayHashMapUnmanaged(u64, void) = .{};
    defer needed.deinit(allocator);

    for (area_names.items) |area| {
        const reg: u8 = if (area.len >= 2) area[1] else 'a';
        var chosen: u64 = fallbackForRegion(reg);
        if (area_counts.get(area)) |counts| {
            var best: ?AreaCount = null;
            for (counts.items) |candidate| {
                if (best == null or candidate.count > best.?.count) best = candidate;
            }
            if (best) |found| chosen = found.bgm;
        }
        try needed.put(allocator, chosen, {});
        for (area_rooms.get(area).?.items) |rid| {
            const room_copy = try allocator.dupe(u8, rid);
            errdefer allocator.free(room_copy);
            const tid = try std.fmt.allocPrint(allocator, "track_{d:0>2}", .{chosen});
            errdefer allocator.free(tid);
            try room_assignments.append(allocator, .{ .room = room_copy, .track = tid });
        }
    }

    for (region_fallback) |fallback| {
        if (fallback.reg == 'a' or fallback.reg == 'i' or fallback.reg == 's') continue;
        try needed.put(allocator, fallback.index, {});
        const room_copy = try std.fmt.allocPrint(allocator, "world_{c}", .{fallback.reg});
        errdefer allocator.free(room_copy);
        const tid = try std.fmt.allocPrint(allocator, "track_{d:0>2}", .{fallback.index});
        errdefer allocator.free(tid);
        try room_assignments.append(allocator, .{ .room = room_copy, .track = tid });
    }

    std.mem.sort(RoomAssignment, room_assignments.items, {}, roomAssignmentLessThan);

    var needed_list: std.ArrayList(u64) = .empty;
    errdefer needed_list.deinit(allocator);
    {
        var it = needed.iterator();
        while (it.next()) |entry| try needed_list.append(allocator, entry.key_ptr.*);
    }
    std.mem.sort(u64, needed_list.items, {}, std.sort.asc(u64));

    return .{
        .assignments = try room_assignments.toOwnedSlice(allocator),
        .needed_indices = try needed_list.toOwnedSlice(allocator),
    };
}

/// Data-driven regional BGM and jukebox compiler. Consumes pre-decoded room
/// IDs and observed music selectors (`RoomMusicInput`) without walking area
/// overlays or decoding event bytecode.
pub fn compileWithRoomInput(
    io: std.Io,
    allocator: std.mem.Allocator,
    image: anytype,
    catalog: Catalog,
    room_inputs: []const RoomMusicInput,
) !Output {
    const body = (try catalog_reader.loadMain(io, allocator, image, catalog)).body;
    const rows = try audio.resources(allocator, body, catalog);

    // The selector table: request 0x401..0x445 -> .8 index, excluding CDSE
    // streams and indices above 28.
    const table_offset: usize = @intCast(selector_table_va - items.main_base);
    if (table_offset + selector_count * 2 > body.len) return error.SourceShort;
    var selector_to_bgm: [selector_count]u64 = @splat(0);
    for (0..selector_count) |sel| {
        const request = std.mem.readInt(u16, body[table_offset + sel * 2 ..][0..2], .little);
        if (request < 0x401 or request > 0x445) continue;
        const index: u64 = request - 0x400;
        if (index > 28) continue;

        for (rows) |row| {
            if (row.index == index) {
                if (std.mem.indexOf(u8, row.path, "CDSE") != null) continue;
                selector_to_bgm[sel] = index;
                break;
            }
        }
    }

    const selection = try resolveAreaAssignments(allocator, &selector_to_bgm, room_inputs);
    var needed: std.AutoArrayHashMapUnmanaged(u64, void) = .{};
    defer needed.deinit(allocator);
    for (selection.needed_indices) |index| try needed.put(allocator, index, {});

    const playlist = try jukebox.playlistIndices(allocator, io, image, catalog);
    for (playlist) |index| try needed.put(allocator, index, {});

    // Disc-derived tracks: sorted indices minus the authored ones.
    var needed_sorted: std.ArrayList(u64) = .empty;
    defer needed_sorted.deinit(allocator);
    {
        var it = needed.iterator();
        while (it.next()) |entry| try needed_sorted.append(allocator, entry.key_ptr.*);
    }
    std.mem.sort(u64, needed_sorted.items, {}, std.sort.asc(u64));

    var wavs: std.ArrayList(WavFile) = .empty;
    var tracks: std.ArrayList(DiscTrack) = .empty;
    for (needed_sorted.items) |index| {
        if (jukebox.isAuthored(index)) continue;
        const row = try audio.rowByIndex(rows, index);
        const exported = try audio.exportResource(
            io,
            allocator,
            image,
            try std.fmt.allocPrint(allocator, "track_{d:0>2}", .{index}),
            row,
        );
        const rel = try std.fmt.allocPrint(allocator, "bgm/{s}", .{exported.track.path});
        try wavs.append(allocator, .{ .relative_path = rel, .bytes = exported.wav_bytes });
        try tracks.append(allocator, .{
            .id = try allocator.dupe(u8, exported.track.id),
            .row = exported.track,
            .source_index = index,
            .source_path = row.path,
        });
    }

    // Authored Kasios compositions: synthesized natively via jukebox.zig.
    const authored_rendered = try jukebox.renderAll(allocator);
    for (authored_rendered) |rendered| {
        try wavs.append(allocator, .{
            .relative_path = rendered.relative_path,
            .bytes = rendered.wav_bytes,
        });
    }

    // The manifest: disc tracks + authored rows, sorted by id; rooms by id.
    var entries: std.ArrayList(TrackEntry) = .empty;
    for (tracks.items) |track| {
        try entries.append(allocator, .{
            .id = track.id,
            .emit = .{ .disc = .{
                .row = track.row,
                .source_index = track.source_index,
                .source_path = track.source_path,
            } },
        });
    }
    for (authored_rendered) |rendered| {
        try entries.append(allocator, .{
            .id = rendered.id,
            .emit = .{ .authored = .{
                .path = rendered.relative_path,
                .title = rendered.title,
                .sample_rate = rendered.sample_rate,
                .frames = rendered.frames,
                .volume = rendered.volume,
                .sha256 = rendered.sha256,
            } },
        });
    }
    std.mem.sort(TrackEntry, entries.items, {}, trackEntryLessThan);

    const AuthoredOut = struct { renderer: []const u8, sha256: []const u8 };
    const TrackOut = struct {
        id: []const u8,
        path: []const u8,
        title: ?[]const u8 = null,
        sample_rate: u32,
        frames: u64,
        loop_start_frame: u64,
        volume: u16,
        source_index: ?u64 = null,
        source_path: ?[]const u8 = null,
        authored: ?AuthoredOut = null,
    };
    const track_rows = try allocator.alloc(TrackOut, entries.items.len);
    for (entries.items, track_rows) |entry, *dst| {
        switch (entry.emit) {
            .disc => |disc_row| {
                dst.* = .{
                    .id = entry.id,
                    .path = try std.fmt.allocPrint(allocator, "bgm/{s}.wav", .{entry.id}),
                    .sample_rate = disc_row.row.sample_rate,
                    .frames = disc_row.row.frames,
                    .loop_start_frame = disc_row.row.loop_start_frame,
                    .volume = disc_row.row.volume,
                    .source_index = disc_row.source_index,
                    .source_path = disc_row.source_path,
                };
            },
            .authored => |authored| {
                dst.* = .{
                    .id = entry.id,
                    .path = authored.path,
                    .title = authored.title,
                    .sample_rate = authored.sample_rate,
                    .frames = authored.frames,
                    .loop_start_frame = 0,
                    .volume = authored.volume,
                    .authored = .{
                        .renderer = jukebox.renderer_version,
                        .sha256 = try allocator.dupe(u8, &authored.sha256),
                    },
                };
            },
        }
    }
    const jukebox_ids = try allocator.alloc([]const u8, playlist.len);
    for (playlist, jukebox_ids) |index, *dst| {
        dst.* = try std.fmt.allocPrint(allocator, "track_{d:0>2}", .{index});
    }

    const manifest = try zon.stringifyAlloc(allocator, .{
        .schema = schema_name,
        .tracks = track_rows,
        .rooms = selection.assignments,
        .jukebox = jukebox_ids,
    });
    return .{ .manifest = manifest, .wavs = try wavs.toOwnedSlice(allocator) };
}

pub fn compile(io: std.Io, allocator: std.mem.Allocator, image: anytype, catalog: Catalog) !Output {
    const rooms = try discoverAreaRooms(allocator, image, io, catalog);
    const room_inputs = try collectRoomMusicSelectors(allocator, io, image, catalog, rooms);
    return compileWithRoomInput(io, allocator, image, catalog, room_inputs);
}

test "field graph shares a continuation and represents a backward edge once" {
    const a = std.testing.allocator;
    // Switch at 0: default runs a forward label search. The second arm
    // falls through to the same continuation, which can revisit the menu.
    const bytes = [_]u8{ 0x2F, 0x82, 0xFC, 0x2E, 0xFB, 0xFC, 0xFB, 0x23, 8 };
    const graph = try fieldGraph(a, &bytes, 0, 8);
    defer graph.deinit(a);
    try std.testing.expectEqual(@as(usize, 5), graph.instructions.len);
    try std.testing.expectEqualSlices(usize, &.{ 3, 5 }, graph.instructions[0].successors);
    try std.testing.expectEqualSlices(usize, &.{7}, graph.instructions[1].successors);
    try std.testing.expectEqualSlices(usize, &.{7}, graph.instructions[3].successors);
    try std.testing.expectEqualSlices(usize, &.{0}, graph.instructions[4].successors);
    try std.testing.expectError(error.FieldInstructionLimit, fieldGraph(a, &bytes, 0, 4));
}

test "field graph rejects bad branch targets and unresolved callbacks" {
    const a = std.testing.allocator;
    try std.testing.expectError(error.FieldBranchOutsideSource, fieldGraph(a, &.{ 0x14, 8, 0xFD }, 0, 8));
    try std.testing.expectError(error.InvalidSwitchTable, fieldGraph(a, &.{ 0x2F, 0x82, 0xFB, 0xFD }, 0, 8));
    try std.testing.expectError(error.UnresolvedFieldCallback, fieldGraph(a, &.{ 0x3D, 0, 0xFD }, 0, 8));
    var failure_pc: usize = 0;
    try std.testing.expectError(error.UnresolvedFieldCallback, fieldGraphLocated(a, &.{ 0x0A, 1, 0x3D, 0, 0xFD }, 0, 8, &failure_pc));
    try std.testing.expectEqual(@as(usize, 2), failure_pc);
    try std.testing.expectError(error.TruncatedFieldInstruction, fieldGraph(a, &.{ 3, 0xFC, 1 }, 0, 8));
}

test "event decode walks the synthetic selftest script without desync" {
    const allocator = std.testing.allocator;
    const script = [_]u8{
        0x01, 0x42, // 1 byte
        0x04, 0x10, 0x20, // cond: 2 bytes
        0x1C, 0xAA, 0xBB, 0xCC, // 3 bytes
        0x3D, 0x07, // 1 byte
        0xFD, // inline wait
        0xF0, // NOP
        0x0A, 0x99, // 1 byte
        0x3F, 0x11, 0x22, // 2 bytes
        0x45, 0x05, // cond 1 byte
        0x45, 0xFF, 0x07, // cond 2 bytes
        0x4A, 0x01, 0x02, // 2 bytes
        0x4C, 0x00, 0x00, 0x03, // zero-add arm: 3 bytes
        0x51, 0x09, 0x08, // 2 bytes
        0x99, // unknown -> stop
    };
    const want_starts = [_]usize{ 0, 2, 5, 9, 11, 12, 13, 15, 18, 20, 23, 26, 30, 33 };
    const rows = try decodeStream(allocator, &script, 0, 10000);
    defer allocator.free(rows);
    // The 14 decoded starts match the reference walk exactly (the unknown
    // opcode row is the last one and stops the walk).
    try std.testing.expectEqual(want_starts.len, rows.len);
    for (want_starts, 0..) |want, i| {
        try std.testing.expectEqual(want, rows[i].pc);
    }
    try std.testing.expect(rows[rows.len - 1].unknown_layout);
    try std.testing.expectEqualSlices(u8, &.{ 0xAA, 0xBB, 0xCC }, rows[2].operands);
    try std.testing.expectEqualSlices(u8, &.{ 0xFF, 0x07 }, rows[9].operands);
}

test "cond layouts resolve the documented selector forms" {
    // 0x4C zero-add arm reads 3 bytes when byte1 == 0.
    const data = [_]u8{ 0x4C, 0x00, 0x00, 0x03, 0x51 };
    try std.testing.expectEqual(@as(?u32, 3), condLayout(0x4C, &data, 0));
    // 0x2F with selector count 0 is unknowable.
    const bad_switch = [_]u8{ 0x2F, 0x80 };
    try std.testing.expectEqual(@as(?u32, null), condLayout(0x2F, &bad_switch, 0));
}

test "switch 2f targets resolve byte labels including the default arm" {
    const allocator = std.testing.allocator;
    // selector 0x82: count 2, so base = pc + 1 + 2 = 3 and the label window
    // is data[pc+2 .. base) = one 0x05 label; its target is the next 0x05.
    const data = [_]u8{ 0x2F, 0x82, 0x05, 0x05, 0xAA, 0x05 };
    const targets = try switch2fTargets(allocator, &data, 0);
    defer allocator.free(targets);
    try std.testing.expectEqual(@as(usize, 3), targets[0]);
    try std.testing.expectEqual(@as(usize, 5), targets[1]);
}

test "parseRoomMusicInput accepts valid suikoden-room-music-input/1 packets" {
    const allocator = std.testing.allocator;
    const valid =
        \\{
        \\  "schema": "suikoden-room-music-input/1",
        \\  "rooms": [
        \\    { "room": "va2_room_0", "music_selectors": [12, 0, 255] },
        \\    { "room": "vb6_room_3" },
        \\    { "room": "vc1_room_1", "music_selectors": [] }
        \\  ]
        \\}
    ;
    const inputs = try parseRoomMusicInput(allocator, valid);
    defer freeRoomMusicInput(allocator, inputs);

    try std.testing.expectEqual(@as(usize, 3), inputs.len);
    try std.testing.expectEqualStrings("va2_room_0", inputs[0].room);
    try std.testing.expectEqualSlices(u8, &.{ 12, 0, 255 }, inputs[0].music_selectors);
    try std.testing.expectEqualStrings("vb6_room_3", inputs[1].room);
    try std.testing.expectEqualSlices(u8, &.{}, inputs[1].music_selectors);
    try std.testing.expectEqualStrings("vc1_room_1", inputs[2].room);
    try std.testing.expectEqualSlices(u8, &.{}, inputs[2].music_selectors);
}

test "parseRoomMusicInput rejects bad schema, malformed room IDs, and out-of-range selectors" {
    const allocator = std.testing.allocator;

    try std.testing.expectError(
        error.InvalidRoomMusicInputSchema,
        parseRoomMusicInput(allocator, "{\"schema\":\"suikoden-room-music-input/2\",\"rooms\":[]}"),
    );
    try std.testing.expectError(
        error.InvalidRoomMusicInputSchema,
        parseRoomMusicInput(allocator, "{\"rooms\":[]}"),
    );
    try std.testing.expectError(
        error.InvalidRoomMusicInput,
        parseRoomMusicInput(allocator, "{\"schema\":\"suikoden-room-music-input/1\"}"),
    );
    try std.testing.expectError(
        error.InvalidRoomId,
        parseRoomMusicInput(allocator, "{\"schema\":\"suikoden-room-music-input/1\",\"rooms\":[{\"room\":\"\"}]}"),
    );
    try std.testing.expectError(
        error.InvalidRoomId,
        parseRoomMusicInput(allocator, "{\"schema\":\"suikoden-room-music-input/1\",\"rooms\":[{\"room\":\"va2\"}]}"),
    );
    try std.testing.expectError(
        error.InvalidRoomId,
        parseRoomMusicInput(allocator, "{\"schema\":\"suikoden-room-music-input/1\",\"rooms\":[{\"room\":\"_room_0\"}]}"),
    );
    try std.testing.expectError(
        error.InvalidRoomId,
        parseRoomMusicInput(allocator, "{\"schema\":\"suikoden-room-music-input/1\",\"rooms\":[{\"room\":\"va2_room_\"}]}"),
    );
    try std.testing.expectError(
        error.InvalidMusicSelector,
        parseRoomMusicInput(allocator, "{\"schema\":\"suikoden-room-music-input/1\",\"rooms\":[{\"room\":\"va2_room_0\",\"music_selectors\":[256]}]}"),
    );
    try std.testing.expectError(
        error.InvalidMusicSelector,
        parseRoomMusicInput(allocator, "{\"schema\":\"suikoden-room-music-input/1\",\"rooms\":[{\"room\":\"va2_room_0\",\"music_selectors\":[-1]}]}"),
    );
    try std.testing.expectError(
        error.InvalidMusicSelector,
        parseRoomMusicInput(allocator, "{\"schema\":\"suikoden-room-music-input/1\",\"rooms\":[{\"room\":\"va2_room_0\",\"music_selectors\":\"bad\"}]}"),
    );
}

test "resolveAreaAssignments picks most-common selector, tie-breaks first-seen, excludes vaa/va1, and uses region fallback" {
    const allocator = std.testing.allocator;
    var selector_to_bgm: [selector_count]u64 = @splat(0);
    selector_to_bgm[1] = 7;
    selector_to_bgm[2] = 9;
    selector_to_bgm[3] = 11;
    // selector 99 stays 0 (invalid/unmapped).

    const inputs = [_]RoomMusicInput{
        // Excluded areas must not appear in assignments or needed tracks.
        .{ .room = "vaa_room_0", .music_selectors = &.{ 1, 1, 1 } },
        .{ .room = "va1_room_0", .music_selectors = &.{ 2, 2, 2 } },
        // va2: selector 2 -> track_09 (count 2) beats selector 1 -> track_07 (count 1).
        .{ .room = "va2_room_0", .music_selectors = &.{ 1, 2, 99 } },
        .{ .room = "va2_room_1", .music_selectors = &.{2} },
        // vb1: tie between track_11 (first-seen, count 2) and track_07 (second-seen, count 2) -> track_11 wins.
        .{ .room = "vb1_room_0", .music_selectors = &.{ 3, 1 } },
        .{ .room = "vb1_room_1", .music_selectors = &.{ 1, 3 } },
        // vc1: only invalid selector 99 -> falls back to region 'c' = track_15.
        .{ .room = "vc1_room_0", .music_selectors = &.{99} },
        // vz1: no selectors -> falls back to region 'z' = track_04.
        .{ .room = "vz1_room_0" },
        // vx1: unknown region 'x' with no selectors -> default fallback = track_05.
        .{ .room = "vx1_room_0" },
    };

    const selection = try resolveAreaAssignments(allocator, &selector_to_bgm, &inputs);
    defer selection.deinit(allocator);

    // Helper to look up assigned track for a room.
    const findTrack = struct {
        fn call(assignments: []const RoomAssignment, room: []const u8) ?[]const u8 {
            for (assignments) |a| {
                if (std.mem.eql(u8, a.room, room)) return a.track;
            }
            return null;
        }
    }.call;

    // Excluded areas absent.
    try std.testing.expectEqual(@as(?[]const u8, null), findTrack(selection.assignments, "vaa_room_0"));
    try std.testing.expectEqual(@as(?[]const u8, null), findTrack(selection.assignments, "va1_room_0"));

    // Most-common wins across rooms in same area.
    try std.testing.expectEqualStrings("track_09", findTrack(selection.assignments, "va2_room_0").?);
    try std.testing.expectEqualStrings("track_09", findTrack(selection.assignments, "va2_room_1").?);

    // Tie-break preserves first-seen order.
    try std.testing.expectEqualStrings("track_11", findTrack(selection.assignments, "vb1_room_0").?);
    try std.testing.expectEqualStrings("track_11", findTrack(selection.assignments, "vb1_room_1").?);

    // Region fallbacks used when no valid selector exists.
    try std.testing.expectEqualStrings("track_15", findTrack(selection.assignments, "vc1_room_0").?);
    try std.testing.expectEqualStrings("track_04", findTrack(selection.assignments, "vz1_room_0").?);
    try std.testing.expectEqualStrings("track_05", findTrack(selection.assignments, "vx1_room_0").?);

    // World fallbacks include b/c/d/e/f/g/h/j/k/z and skip a/i/s.
    try std.testing.expectEqual(@as(?[]const u8, null), findTrack(selection.assignments, "world_a"));
    try std.testing.expectEqual(@as(?[]const u8, null), findTrack(selection.assignments, "world_i"));
    try std.testing.expectEqual(@as(?[]const u8, null), findTrack(selection.assignments, "world_s"));
    try std.testing.expectEqualStrings("track_12", findTrack(selection.assignments, "world_b").?);
    try std.testing.expectEqualStrings("track_04", findTrack(selection.assignments, "world_z").?);

    // Assignments are sorted lexicographically by room ID.
    for (1..selection.assignments.len) |i| {
        try std.testing.expect(std.mem.lessThan(u8, selection.assignments[i - 1].room, selection.assignments[i].room));
    }
}
