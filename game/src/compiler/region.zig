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
const sort = @import("sort.zig");
const ps1_reader = @import("ps1_reader.zig");
const audio = @import("audio.zig");
const catalog_reader = @import("catalog.zig");
const disc = @import("disc.zig");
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
        0x3B => {
            // Original 1995 Japan (SLPS_000.97) VA3.BIN room 1 (Odessa's death,
            // 0x29A82) encodes count=5 with only 4 member IDs (08 02 01 23)
            // before opcode 0x34 03 (fixed to count=4 in Japan 1.1 / NA / PAL).
            // MAIN.EXE (0x8013E770) loops up to party_count (4), so it only
            // consumes those 4 IDs and executes 0x34 cleanly.
            if (b[0] == 5 and pc + 10 <= data.len and
                std.mem.eql(u8, data[pc + 2 .. pc + 10], &.{ 0x08, 0x02, 0x01, 0x23, 0x34, 0x03, 0x02, 0x00 }))
                return 5;
            return 1 + @as(u32, b[0]);
        },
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

    pub fn hasInstruction(self: FieldGraph, opcode: u8, operands: []const u8) bool {
        for (self.instructions) |instruction| {
            if (instruction.row.op == opcode and std.mem.eql(u8, instruction.row.operands, operands)) return true;
        }
        return false;
    }

    /// Match adjacent decoded instructions without crossing a gap between branch arms.
    pub fn consecutiveOpcodes(self: FieldGraph, start: usize, ops: []const u8) bool {
        if (start > self.instructions.len or ops.len > self.instructions.len - start) return false;
        const rows = self.instructions[start..][0..ops.len];
        for (rows, ops, 0..) |inst, op, i| {
            if (inst.row.op != op or (i > 0 and rows[i - 1].end != inst.row.pc)) return false;
        }
        return true;
    }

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
pub fn readFieldInstruction(data: []const u8, pc: usize, purpose: enum { compile, trace }) !FieldInstruction {
    if (pc >= data.len) return error.FieldBranchOutsideSource;
    const op = data[pc];
    const tail = data[pc + 1 ..];
    var callback: ?FieldCallback = null;
    const count: usize = switch (op) {
        0x3D => blk: {
            if (callbackContract(data, pc)) |known| {
                if (known.kind != null or purpose == .trace) {
                    callback = known.kind;
                    break :blk known.span;
                }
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
    return callbackImportTarget(data, data[pc + 1]);
}

fn callbackImportTarget(data: []const u8, selector: u8) ?usize {
    const root = callbackPointer(data, 0) orelse return null;
    const imports = callbackPointer(data, root + 16) orelse return null;
    const target = callbackPointer(data, imports + 4 * (10 + @as(usize, selector))) orelse return null;
    return if (target % 4 == 0) target else null;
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

const CallbackBody = struct {
    bytes: []const u8,
    target: usize,

    fn word(self: CallbackBody, offset: usize) u32 {
        const start = self.target + offset;
        if (start > self.bytes.len or self.bytes.len - start < 4) return 0;
        return std.mem.readInt(u32, self.bytes[start..][0..4], .little);
    }

    /// The leaf return, or the stack restoration in a framed return's delay slot.
    fn returns(self: CallbackBody, offset: usize) bool {
        return self.bytes.len - self.target >= offset + 8 and self.word(offset) == 0x03e00008;
    }

    fn scratchAddress(self: CallbackBody, store: usize) ?u32 {
        const high = self.word(store - 4);
        const low = self.word(store);
        if (high >> 16 != 0x3c01 or low >> 16 != 0xac24) return null;
        return relocatedAddress(high, low);
    }

    fn relocatedAddress(high: u32, low: u32) u32 {
        const displacement: i16 = @bitCast(@as(u16, @truncate(low)));
        return (high << 16) +% @as(u32, @bitCast(@as(i32, displacement)));
    }

    /// Sum increments or decrements written back to the script cursor. These handler
    /// blocks load the cursor from a cell, apply ADDIU and store through that same
    /// cell. The register relationships also cover stores in branch delay slots.
    fn cursorUpdates(self: CallbackBody, first: usize, end: usize, direction: i16) usize {
        var count: usize = 0;
        var offset = first;
        while (offset < end) : (offset += 4) {
            const store = self.word(offset);
            if (store & 0xfc00ffff != 0xac000000) continue;
            const cell = store & 0x03e00000;
            const cursor = store & 0x001f0000;
            const advance = 0x24000000 | (cursor << 5) | cursor;
            const load = 0x8c000000 | cell | cursor;
            for (1..4) |distance| {
                const delta = distance * 4;
                if (offset < delta) break;
                const update = self.word(offset - delta);
                const step: i16 = @bitCast(@as(u16, @truncate(update)));
                if (update & 0xffff0000 == advance and step * @as(i32, direction) > 0) {
                    var lookback: usize = delta + 4;
                    while (lookback <= delta + 0x20 and lookback <= offset) : (lookback += 4) {
                        if (self.word(offset - lookback) == load) {
                            count += @abs(step);
                            break;
                        }
                    }
                    break;
                }
            }
        }
        return count;
    }

    /// Retry blocks rewind the selector and the opcode after the payload.
    fn rewindPayload(self: CallbackBody, first: usize, end: usize) ?usize {
        return std.math.sub(usize, self.cursorUpdates(first, end, -1), 2) catch null;
    }

    fn partyMemberMode(self: CallbackBody) ?enum { party_member, cursor_only, developed_dock } {
        // Test the six party slots after reading one character index.
        const matched = (self.word(0) == 0x3c02801c and self.returns(0x184) and self.word(0x110) == 0x2a220006) or
            (self.word(0) == 0x3c02801c and self.returns(0x158) and self.word(0x104) == 0x2a220006);
        if (!matched) return null;
        return switch (self.scratchAddress(0x28) orelse return null) {
            0x800526f4, 0x800513f4, 0x800513c4 => .cursor_only,
            0x80080558, 0x800847f0, 0x8007da84, 0x80081c4c, 0x8007dc6c, 0x80081e54, 0x8007dc08 => .developed_dock,
            else => .party_member,
        };
    }

    /// Validate the indirect phase dispatch: a checked index is scaled by
    /// four, added to a relocated table pointer, and loaded before JR.
    fn phaseTable(self: CallbackBody, jump: usize, routine_end: usize) bool {
        if (self.word(jump) != 0x00400008 or
            self.word(jump - 8) != 0x8c220000 or self.word(jump - 12) != 0x00220821 or
            self.word(jump - 16) >> 16 != 0x2421 or self.word(jump - 20) >> 16 != 0x3c01 or
            self.word(jump - 24) != 0x00031080) return false;
        const bound_offset = if (self.word(jump - 36) >> 16 == 0x3402) jump - 36 else jump - 40;
        const bound = self.word(bound_offset);
        const count: usize = if (self.word(jump - 32) >> 16 == 0x2c62 and self.word(jump - 28) >> 16 == 0x1040 and (self.word(jump - 32) & 0xffff) <= 16)
            self.word(jump - 32) & 0xffff
        else blk: {
            if (self.word(bound_offset + 4) != 0x0043102b or self.word(bound_offset + 8) >> 16 != 0x1440) return false;
            if (bound >> 16 != 0x3402 or bound & 0xffff > 15) return false;
            break :blk (bound & 0xffff) + 1;
        };
        const table = relocatedAddress(self.word(jump - 20), self.word(jump - 16));
        if (table < 0x80010000) return false;
        for (0..count) |index| {
            const target = callbackPointer(self.bytes, table - 0x80010000 + index * 4) orelse return false;
            if (target % 4 != 0 or target <= self.target + jump or target >= self.target + routine_end) return false;
        }
        return true;
    }
};

/// The developed dock scripts use the party query as part of a source-only
/// scene. Identify that import without admitting it to ordinary field lowering.
pub fn isDevelopedDockPartyQuery(data: []const u8) bool {
    const target = callbackImportTarget(data, 3) orelse return false;
    const body = CallbackBody{ .bytes = data, .target = target };
    return body.partyMemberMode() == .developed_dock and body.cursorUpdates(0x40, 0x68, 1) == 1;
}

const CallbackContract = struct {
    kind: ?FieldCallback,
    span: usize,
};

fn callbackContract(data: []const u8, pc: usize) ?CallbackContract {
    const target = callbackTarget(data, pc) orelse return null;
    const body = CallbackBody{ .bytes = data, .target = target };
    const selector = data[pc + 1];
    const payload = data[pc + 2 ..];
    const first = body.word(0);
    var kind: ?FieldCallback = .cursor_only;
    const count: usize = switch (selector) {
        0x00 => if (first == 0x27bdffc8 and body.returns(0x910) and body.phaseTable(0x458, 0x918))
            body.cursorUpdates(0xa8, 0x170, 1)
        else if (first == 0x3c02801c and ((body.returns(0x1c4) and body.word(0x18) == 0x8c420038) or
            (body.returns(0x1cc) and body.word(0x20) == 0x8c420038)))
        blk: {
            kind = .actor_side;
            break :blk body.cursorUpdates(0x30, 0x88, 1);
        } else return null,
        0x01 => if (first == 0x8c830004 and (body.returns(0x9c) or body.returns(0x90)) and body.word(0x34) == 0x90638003) blk: {
            const context = body.scratchAddress(8) orelse return null;
            const full_check = switch (context) {
                // VB5A2's full-party test uses 0x80083fe8 on NA 1.0 and
                // 0x80083ff4 on later discs. Only its four scratch references move.
                0x80083fe8,
                0x80083ff4,
                0x80082c64,
                0x800992b8,
                0x80052054,
                0x80081e38,
                0x8007f050,
                0x80095368,
                0x80051018,
                0x80080e64,
                0x8007e07c,
                0x80094380,
                0x800513c4,
                0x80050f8c,
                => true,
                else => false,
            };
            kind = if (full_check and payload.len != 0 and payload[0] == 5) .party_full else .party_count;
            break :blk body.cursorUpdates(0, 0x20, 1);
        } else if (first == 0x3c02801c and body.returns(0x714) and body.word(0xc) == 0xafbf004c)
            (body.rewindPayload(0x610, 0x6ec) orelse return null)
        else
            return null,
        0x02 => if (body.returns(0x78) and ((first == 0x8c830004 and body.word(0x24) == 0x8c63801c) or
            (first == 0x8c850004 and body.word(0x38) == 0x8c63801c)))
        blk: {
            kind = .currency;
            break :blk body.cursorUpdates(0, 0x20, 1);
        } else if (first == 0x3c02801c and body.returns(0x1664) and body.phaseTable(0x7e0, 0x166c))
            body.cursorUpdates(0x150c, 0x1620, 1)
        else
            return null,
        0x03 => blk: {
            kind = switch (body.partyMemberMode() orelse return null) {
                .cursor_only => .cursor_only,
                .developed_dock => null,
                .party_member => .party_member,
            };
            break :blk body.cursorUpdates(0x40, 0x68, 1);
        },
        0x05 => blk: {
            const jp10_05 = first == 0x27bdffc8 and body.returns(0x6e4) and body.word(0x330) == 0x8c420038;
            if (!jp10_05 and (first != 0x27bdffc8 or !body.returns(0x700) or body.word(0x32c) != 0x8c420038)) return null;
            const header = body.cursorUpdates(0xc8, 0x160, 1);
            if (header != 3 or payload.len < header or payload[header - 1] > 6) return null;
            const triple = if (jp10_05)
                body.cursorUpdates(0x2f0, 0x374, 1) + body.cursorUpdates(0x420, 0x464, 1)
            else
                body.cursorUpdates(0x2fc, 0x374, 1) + body.cursorUpdates(0x424, 0x464, 1);
            if (triple != 3) return null;
            if (payload.len >= 6 and payload[2] == 1 and payload[0] == 40 and payload[1] == 26 and
                std.mem.eql(u8, payload[4..6], &.{ 1, 0 })) kind = .toran_cast;
            break :blk header + triple * @as(usize, payload[header - 1]);
        },
        0x06 => if (first == 0x27bdffe0 and body.returns(0xab8) and body.word(4) == 0xafbf001c)
            (body.rewindPayload(0x9d0, 0xa88) orelse return null)
        else if (first == 0x27bdffe0 and body.returns(0xa5c) and body.word(0xc) == 0xafbf001c)
            (body.rewindPayload(0x960, 0xa30) orelse return null)
        else
            return null,
        0x07 => if (first == 0x3c02801c and (body.returns(0x6a8) or body.returns(0x6b0)) and body.word(0xc) == 0xafbf0048)
            (body.rewindPayload(0x5cc, 0x690) orelse return null)
        else
            return null,
        0x08 => if (first == 0x27bdffe8 and ((body.returns(0x274) and body.word(4) == 0xafbf0014) or
            (body.returns(0x27c) and body.word(0xc) == 0xafbf0014)))
            (body.rewindPayload(0x1e4, 0x260) orelse return null)
        else
            return null,
        0x09 => if (first == 0x27bdffe8 and body.returns(0x2a8) and body.word(4) == 0xafbf0010)
            (body.rewindPayload(0x260, 0x288) orelse return null)
        else
            return null,
        0x0b, 0x0c => blk: {
            const with_control = selector == 0x0b;
            const loop = if (with_control) @as(usize, 0x9c) else 0x84;
            if (first != (if (with_control) @as(u32, 0x27bdffd0) else 0x27bdffd8) or
                !(body.returns(if (with_control) 0xf8 else 0xe0) or body.returns(if (with_control) 0xfc else 0xe4)) or
                body.word(loop) >> 16 != 0x2c42) return null;
            const loop_end = if (with_control) @as(usize, 0x6c) else 0x54;
            const loop_start = if (with_control) @as(usize, 0x44) else 0x2c;
            const width = body.cursorUpdates(loop_start, loop_end, 1);
            if (width == 0 or body.word(loop) & 0xffff > 6) return null;
            break :blk body.cursorUpdates(0x18, loop_start, 1) + width * (body.word(loop) & 0xffff);
        },
        0x0d => if (first == 0x27bdffd8 and body.returns(0x9a4) and (body.word(4) == 0xafbf0024 or body.word(0xc) == 0xafbf0024))
            body.cursorUpdates(0x944, 0x994, 1)
        else
            return null,
        0x0e => if (first == 0x27bdffb8 and body.returns(0xfd4) and body.phaseTable(0x620, 0xfdc))
            body.cursorUpdates(0xf48, 0xf84, 1)
        else if (first == 0x27bdffb8 and body.returns(0xffc) and body.phaseTable(0x63c, 0x1004))
            body.cursorUpdates(0xf70, 0xfb0, 1)
        else
            return null,
        0x0f => blk: {
            const jp10_0f = first == 0x27bdff98 and body.returns(0x1a7c) and body.phaseTable(0xcbc, 0x1a84);
            if ((!jp10_0f and (first != 0x27bdff98 or !body.returns(0x19f8) or !body.phaseTable(0xc6c, 0x1a00))) or
                body.word(0x280) != 0x340200ff or payload.len == 0) return null;
            const prefix_width = if (payload[0] == 0xff) body.cursorUpdates(0x2a4, 0x2a8, 1) else 0;
            break :blk prefix_width + body.cursorUpdates(0x2a8, if (jp10_0f) 0x334 else 0x330, 1);
        },
        0x10 => if (first == 0x27bdffe0 and ((body.returns(0x3ec) and body.word(8) == 0xafb10014) or
            (body.returns(0x3f8) and body.word(4) == 0xafb20018)))
            body.cursorUpdates(0x394, 0x3f0, 1)
        else
            return null,
        0x11 => if (first >> 16 == 0x3c02 and body.returns(0xeac) and body.word(8) == 0x27bdff58)
            body.cursorUpdates(0x184, 0x5a0, 1)
        else if (first == 0x27bdff58 and body.returns(0xec0))
            body.cursorUpdates(0x1c0, 0x5b0, 1)
        else
            return null,
        0x12 => blk: {
            const jp10_12 = first == 0x3c02801c and body.returns(0x194) and body.word(0x178) == 0x0046102b;
            if (!jp10_12 and (first != 0x3c02801c or !body.returns(0x18c) or body.word(0x178) != 0x0046102b)) return null;
            kind = switch (body.scratchAddress(if (jp10_12) 0x1c else 0x18) orelse return null) {
                0x80064538, 0x8006370C, 0x80063690 => .dice_setup,
                0x800814d4, 0x8007FECC, 0x8007FE68, 0x8007dc6c, 0x8007dc08, 0x80081e54 => .alternate_dice_setup,
                else => .cursor_only,
            };
            const header = body.cursorUpdates(0xd8, 0x134, 1);
            const item_width = body.cursorUpdates(0x134, 0x178, 1);
            if (header != 2 or item_width != 1 or payload.len < header) return null;
            break :blk header + item_width * @as(usize, payload[header - 1]);
        },
        0x13 => if (first >> 16 == 0x3c03 and body.returns(0x48) and body.word(8) == 0x8c820004)
            body.cursorUpdates(0x30, 0x50, 1)
        else
            return null,
        0x14 => blk: {
            if (!body.returns(0x54) or body.word(8) != 0x90820002) return null;
            kind = switch (body.scratchAddress(4) orelse return null) {
                0x80064538, 0x8006370C, 0x80063690 => .dice_wait,
                0x800814d4, 0x8007FECC, 0x8007FE68, 0x8007dc6c, 0x8007dc08, 0x80081e54 => .alternate_dice_wait,
                else => .cursor_only,
            };
            break :blk body.rewindPayload(0x18, 0x54) orelse return null;
        },
        0x15 => if (first >> 16 == 0x3c02 and body.returns(0x74) and body.word(0xc) == 0x8c450048)
            (body.rewindPayload(0x4c, 0x74) orelse return null)
        else
            return null,
        0x16 => blk: {
            if (first != 0x8c850004 or !body.returns(0x90) or (body.word(0x50) != 0x90620190 and body.word(0x50) != 0x90228190)) return null;
            kind = .story_mask;
            break :blk body.cursorUpdates(0, 0x50, 1);
        },
        0x17 => blk: {
            if (first != 0x3c03801c or !body.returns(0x94) or body.word(4) != 0x90638034) return null;
            kind = .castle_tier;
            break :blk 0;
        },
        0x19 => if (first == 0x27bdffa8 and body.returns(0x21d4) and body.phaseTable(0x7ec, 0x21dc))
            body.cursorUpdates(0x20f4, 0x21ac, 1)
        else if (first == 0x27bdffa8 and body.returns(0x2204) and body.phaseTable(0x800, 0x220c))
            body.cursorUpdates(0x2124, 0x21dc, 1)
        else
            return null,
        0x1a => blk: {
            if (first != 0x8c850004 or !body.returns(0x6c) or (body.word(0x2c) != 0x90621af4 and body.word(0x2c) != 0x90229af4)) return null;
            kind = .recruit_dead;
            break :blk body.cursorUpdates(0, 0x28, 1);
        },
        0x1b => blk: {
            const jp10_1b = first == 0x27bdffe0 and body.returns(0x90) and body.word(0x78) == 0x8c420064;
            if (!jp10_1b and (first != 0x27bdffe0 or !body.returns(0x90) or body.word(0x78) != 0x8c620064)) return null;
            // The relocated handler uploads a single palette row.
            const ok = if (jp10_1b)
                body.word(0x50) == 0x34020100 and body.word(0x58) == 0x34020001 and body.word(0x80) == 0x0040f809
            else
                body.word(0x60) == 0x34020100 and body.word(0x68) == 0x34020001 and body.word(0x80) == 0x0040f809;
            if (!ok) kind = null;
            break :blk body.cursorUpdates(0x14, 0x50, 1);
        },
        0x1c => if (first == 0x27bdffc0 and body.returns(0x1aec) and body.phaseTable(0x338, 0x1af4))
            body.cursorUpdates(0x1a88, 0x1ad4, 1)
        else
            return null,
        else => return null,
    };
    // The import selector itself precedes the native handler's payload.
    if (count > payload.len or (count == 0 and selector != 0x09 and selector != 0x14 and selector != 0x15 and selector != 0x17)) return null;
    return .{ .kind = kind, .span = count + 1 };
}

fn callbackPointer(data: []const u8, offset: usize) ?usize {
    return ps1_reader.tryPointer(data, offset, 0x80010000);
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
    if (start < 0x8C or pc != start + 0x16C or start + 0x1AF > data.len) return null;
    if (!std.mem.startsWith(u8, data[start..], &.{ 0x32, 4, 2, 17, 1, 3, 5, 0x33, 0x0A, 5 }) or
        !std.mem.eql(u8, data[pc - 3 .. pc + 5], &.{ 0x24, 0x0A, 20, 3, 10, 255, 28, 0xFD }) or
        !std.mem.eql(u8, data[start - 0x8C ..][0..10], &.{ 0x0B, 255, 255, 0x0C, 28, 28, 8, 8, 8, 6 }) or
        !std.mem.startsWith(u8, data[start + 0x1A0 ..], &.{ 0x11, 4, 2, 0x0B, 4, 0x12, 0, 78, 0x1C, 0, 0, 0x25 })) return null;
    return start + 0x1A0;
}

pub fn findSaradyTeaStart(data: []const u8) ?usize {
    const signature = [_]u8{ 0x32, 4, 2, 17, 1, 3, 5, 0x33, 0x0A, 5 };
    var cursor: usize = 0x8C;
    while (cursor < data.len) {
        const rel = std.mem.indexOf(u8, data[cursor..], &signature) orelse return null;
        const start = cursor + rel;
        if (saradyTeaContinuation(data, start, start + 0x16C) != null) return start;
        cursor = start + 1;
    }
    return null;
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
            if ((start_pc == 0x45D18 or start_pc == 0x45D04) and a.row.pc == start_pc + 23 and b.row.pc == a.row.pc + 1 and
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

const readU16At = ps1_reader.readU16;

const readU32At = ps1_reader.readU32;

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

    fn samePlacement(a: Entity, b: Entity) bool {
        return a.id == b.id and a.flags == b.flags and a.x_half == b.x_half and a.y_half == b.y_half;
    }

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

/// Pair an event owner across editions. A single inserted or removed record can
/// shift repeated placements onto the wrong scripts. The matching prefix and
/// suffix bound every position at which the extra record could have occurred.
pub fn counterpart(index: usize, source: []const Entity, other: []const Entity) ?Entity {
    const actor = source[index];
    if (source.len == other.len and actor.samePlacement(other[index])) return other[index];
    const removed = source.len > other.len;
    const longer = if (removed) source else other;
    const shorter = if (removed) other else source;
    if (longer.len - shorter.len == 1) {
        var first = shorter.len;
        while (first > 0 and shorter[first - 1].samePlacement(longer[first])) first -= 1;
        var last: usize = 0;
        while (last < shorter.len and shorter[last].samePlacement(longer[last])) last += 1;
        if (first <= last) {
            if (index < first) return other[index];
            if (removed and index > last) return other[index - 1];
            if (!removed and index >= last) return other[index + 1];
            return null;
        }
    }
    for (source, 0..) |e, i| if (i != index and actor.samePlacement(e)) return null;
    var found: ?Entity = null;
    for (other) |e| {
        if (!actor.samePlacement(e)) continue;
        if (found != null) return null;
        found = e;
    }
    return found;
}

test "field event owner follows a single roster shift past repeated placements" {
    const start: Entity = .{ .id = 1, .flags = 0, .x_half = 0, .y_half = 0, .stream_offsets = .{ null, null, 8 } };
    var duplicate = start;
    duplicate.id = 2;
    var later = start;
    later.id = 3;
    var last = later;
    last.stream_offsets[2] = 99;
    const us = [_]Entity{ start, duplicate, duplicate, later, last };
    const jp = [_]Entity{ start, duplicate, later, last };
    try std.testing.expectEqual(start, counterpart(0, &us, &jp).?);
    try std.testing.expect(counterpart(1, &us, &jp) == null);
    try std.testing.expect(counterpart(2, &us, &jp) == null);
    try std.testing.expectEqual(later, counterpart(3, &us, &jp).?);
    try std.testing.expectEqual(last, counterpart(4, &us, &jp).?);
    try std.testing.expect(counterpart(1, &jp, &us) == null);
    try std.testing.expectEqual(later, counterpart(2, &jp, &us).?);
    try std.testing.expectEqual(last, counterpart(3, &jp, &us).?);
}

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
/// (`suikoden-room-music-input/1`, ZON). Validates schema, room IDs,
/// and optional `music_selectors`. Caller frees via `freeRoomMusicInput`.
pub fn parseRoomMusicInput(allocator: std.mem.Allocator, raw_bytes: []const u8) ![]RoomMusicInput {
    const EntryDoc = struct {
        room: ?[]const u8 = null,
        music_selectors: []const i64 = &.{},
    };
    const Doc = struct {
        schema: ?[]const u8 = null,
        rooms: ?[]const EntryDoc = null,
    };

    var parse_arena = std.heap.ArenaAllocator.init(allocator);
    defer parse_arena.deinit();
    const a = parse_arena.allocator();

    const trimmed = std.mem.trim(u8, raw_bytes, " \t\r\n");
    if (trimmed.len == 0 or trimmed[0] != '.') return error.InvalidRoomMusicInput;
    const doc = zon.parseFromSliceLeaky(Doc, a, raw_bytes, .{ .ignore_unknown_fields = true }) catch return error.InvalidRoomMusicInput;

    const schema = doc.schema orelse return error.InvalidRoomMusicInputSchema;
    if (!std.mem.eql(u8, schema, room_music_input_schema)) return error.InvalidRoomMusicInputSchema;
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
        const room = entry.room orelse return error.InvalidRoomId;
        if (parseAreaPrefix(room) == null) return error.InvalidRoomId;
        const selectors = try allocator.alloc(u8, entry.music_selectors.len);
        errdefer allocator.free(selectors);
        for (entry.music_selectors, selectors) |raw, *dst| {
            if (raw < 0 or raw > 255) return error.InvalidMusicSelector;
            dst.* = @intCast(raw);
        }
        const owned_room = try allocator.dupe(u8, room);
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
    sort.strings(area_names.items);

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
    const exe = try @import("ps1_release.zig").executables(io, allocator, image, catalog);
    defer exe.deinit(allocator);
    const layout = try @import("ps1_release.zig").MainLayout.forRelease(exe.profile.id);
    const body = exe.main.body;
    const rows = try audio.resources(allocator, body, catalog);

    // The selector table: request 0x401..0x445 -> .8 index, excluding CDSE
    // streams and indices above 28.
    const table_offset: usize = @intCast(layout.lateData(selector_table_va) - items.main_base);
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
        \\.{
        \\    .schema = "suikoden-room-music-input/1",
        \\    .rooms = .{
        \\        .{ .room = "va2_room_0", .music_selectors = .{ 12, 0, 255 } },
        \\        .{ .room = "vb6_room_3" },
        \\        .{ .room = "vc1_room_1", .music_selectors = .{} },
        \\    },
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
        parseRoomMusicInput(allocator, ".{ .schema = \"suikoden-room-music-input/2\", .rooms = .{} }"),
    );
    try std.testing.expectError(
        error.InvalidRoomMusicInputSchema,
        parseRoomMusicInput(allocator, ".{ .rooms = .{} }"),
    );
    try std.testing.expectError(
        error.InvalidRoomMusicInput,
        parseRoomMusicInput(allocator, ".{ .schema = \"suikoden-room-music-input/1\" }"),
    );
    try std.testing.expectError(
        error.InvalidRoomId,
        parseRoomMusicInput(allocator, ".{ .schema = \"suikoden-room-music-input/1\", .rooms = .{.{ .room = \"\" }} }"),
    );
    try std.testing.expectError(
        error.InvalidRoomId,
        parseRoomMusicInput(allocator, ".{ .schema = \"suikoden-room-music-input/1\", .rooms = .{.{ .room = \"va2\" }} }"),
    );
    try std.testing.expectError(
        error.InvalidRoomId,
        parseRoomMusicInput(allocator, ".{ .schema = \"suikoden-room-music-input/1\", .rooms = .{.{ .room = \"_room_0\" }} }"),
    );
    try std.testing.expectError(
        error.InvalidRoomId,
        parseRoomMusicInput(allocator, ".{ .schema = \"suikoden-room-music-input/1\", .rooms = .{.{ .room = \"va2_room_\" }} }"),
    );
    try std.testing.expectError(
        error.InvalidMusicSelector,
        parseRoomMusicInput(allocator, ".{ .schema = \"suikoden-room-music-input/1\", .rooms = .{.{ .room = \"va2_room_0\", .music_selectors = .{256} }} }"),
    );
    try std.testing.expectError(
        error.InvalidMusicSelector,
        parseRoomMusicInput(allocator, ".{ .schema = \"suikoden-room-music-input/1\", .rooms = .{.{ .room = \"va2_room_0\", .music_selectors = .{-1} }} }"),
    );
    try std.testing.expectError(
        error.InvalidRoomMusicInput,
        parseRoomMusicInput(allocator, ".{ .schema = \"suikoden-room-music-input/1\", .rooms = .{.{ .room = \"va2_room_0\", .music_selectors = \"bad\" }} }"),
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

test "field callback operands follow the relocated MIPS cursor update" {
    const base = 0x80010000;
    const root = 0x10;
    const imports = 0x30;
    const currency_import = imports + 4 * (10 + 2);
    const routine = 0x80;
    const script = 0x110;
    const words = [_]struct { offset: usize, word: u32 }{
        .{ .offset = 0, .word = base + root },
        .{ .offset = root + 16, .word = base + imports },
        .{ .offset = currency_import, .word = base + routine },
        .{ .offset = routine, .word = 0x8c830004 }, // lw v1,4(a0)
        .{ .offset = routine + 0x0c, .word = 0x8c620000 }, // lw v0,0(v1)
        .{ .offset = routine + 0x18, .word = 0x24420001 }, // addiu v0,v0,1
        .{ .offset = routine + 0x1c, .word = 0xac620000 }, // sw v0,0(v1)
        .{ .offset = routine + 0x24, .word = 0x8c63801c }, // lw v1,balance(v1)
        .{ .offset = routine + 0x78, .word = 0x03e00008 }, // jr ra
    };
    var data: [script + 4]u8 = @splat(0);
    for (words) |w| std.mem.writeInt(u32, data[w.offset..][0..4], w.word, .little);
    data[script..][0..4].* = .{ 0x3d, 2, 30, 0xfd };
    const instruction = try readFieldInstruction(&data, script, .compile);
    try std.testing.expectEqual(FieldCallback.currency, instruction.callback.?);
    try std.testing.expectEqual(script + 3, instruction.end);

    // A cursor update with a different immediate consumes two payload bytes.
    std.mem.writeInt(u32, data[routine + 0x18 ..][0..4], 0x24420002, .little);
    const wider = try readFieldInstruction(&data, script, .compile);
    try std.testing.expectEqual(script + 4, wider.end);
    try std.testing.expectError(error.UnresolvedFieldCallback, readFieldInstruction(data[0 .. script + 3], script, .compile));

    // A store through a different cell does not establish a script advance.
    std.mem.writeInt(u32, data[routine + 0x1c ..][0..4], 0xac820000, .little);
    try std.testing.expectError(error.UnresolvedFieldCallback, readFieldInstruction(&data, script, .compile));
}
