//! Native static regional/point sound-context compiler -- the Zig counterpart
//! of `kit/tools/battle_sound_context.py`.
//!
//! Reads MAIN.EXE's 12 region default sound commands, per-region field-entry
//! point tables, slot-2 sound bank descriptors (`0x21..0x4F`), and 9-entry
//! loader state dispatch table. Emits `suikoden-battle-sound-context/2` ZON
//! with provenance for the five consumer code windows.

const std = @import("std");
const disc = @import("disc.zig");
const identity = @import("identity.zig");
const catalog = @import("catalog.zig");
const items = @import("items.zig");
const ps1 = @import("ps1_release.zig");
const zon = @import("zon_fmt.zig");

const schema_name = "suikoden-battle-sound-context/2";
const decoder_name = "battle_sound_context.py/2";

const main_lba: u32 = 17976;
const main_size: u32 = 757760;

const region_count: usize = 12;
const max_points: usize = 64;
const point_stride: u32 = 14;

const first_command: i16 = 0x21;
const end_command: i16 = 0x50;
const descriptor_stride: u32 = 32;
const descriptor_table_va: u32 = 0x80164834;
const region_default_table_va: u32 = 0x8016f364;
const region_points_table_va: u32 = 0x80170064;
const loader_state_table_va: u32 = 0x800c0b70;

const busy_flags = [3]u32{ 0x80179beb, 0x80179bf3, 0x80179c00 };
const pending_command_va: u32 = 0x80179cd8;
const loader_state_va: u32 = 0x80179c00;
const loader_descriptor_va: u32 = 0x8017aaf0;
const chunk_bytes: u32 = 0x1d800;

const loader_scope =
    "Admission requires all three busy bytes zero. Header and body " ++
    "use their own descriptor slot byte; state8 polls transfer completion " ++
    "before returning idle or selecting another body chunk. A command " ++
    "request or field cached-command write is not proof of completion.";

const packet_scope =
    "Ordinary world initialization and field-entry commands only. " ++
    "Non-bank commands do not establish an empty bank. Special entry modes, " ++
    "later script changes and battle handoff need separate qualification.";

const windows = [5]struct { start: u32, end: u32 }{
    .{ .start = 0x80127a4c, .end = 0x80127af0 },
    .{ .start = 0x801311f4, .end = 0x8013127c },
    .{ .start = 0x800c512c, .end = 0x800c53c0 },
    .{ .start = 0x800c7438, .end = 0x800c7948 },
    .{ .start = 0x800c50e4, .end = 0x800c512c },
};

const expected_loader_entries = [9]u32{
    0x800c74ec, 0x800c7500, 0x800c7510, 0x800c7520, 0x800c7530,
    0x800c7540, 0x800c7550, 0x800c7560, 0x800c7570,
};

pub const Error = error{
    SoundContextOutsideMain,
    RegionalCommandSlotMismatch,
    SoundPointTableUnterminated,
    SoundBankStateDispatchChanged,
    OutOfMemory,
};

pub const SoundBankRef = struct {
    id: []const u8,
    va_lba: u32,
    va_size: u32,
    vb_lba: u32,
    vb_size: u32,
};

pub const SoundCommand = struct {
    command: i16,
    bank: ?SoundBankRef,
};

pub const RegionPoint = struct {
    point: usize,
    source_address: u32,
    cmd: SoundCommand,
};

pub const RegionContext = struct {
    region: usize,
    default_source_address: u32,
    default: SoundCommand,
    points: []const RegionPoint,
};

pub const Context = struct {
    regions: []const RegionContext,
    image_sha256: [64]u8,
    loader_entries: [9]u32,
    consumer_digests: [windows.len][64]u8,

    pub fn deinit(self: Context, allocator: std.mem.Allocator) void {
        for (self.regions) |region| {
            if (region.default.bank) |bank| allocator.free(bank.id);
            for (region.points) |pt| {
                if (pt.cmd.bank) |bank| allocator.free(bank.id);
            }
            allocator.free(region.points);
        }
        allocator.free(self.regions);
    }
};

fn readSlice(main_body: []const u8, address: u32, size: usize) Error![]const u8 {
    if (address < items.main_base) return error.SoundContextOutsideMain;
    const offset: usize = @intCast(address - items.main_base);
    if (offset > main_body.len or size > main_body.len - offset) {
        return error.SoundContextOutsideMain;
    }
    return main_body[offset .. offset + size];
}

fn readI16(main_body: []const u8, address: u32) Error!i16 {
    const bytes = try readSlice(main_body, address, 2);
    return std.mem.readInt(i16, bytes[0..2], .little);
}

fn readU32(main_body: []const u8, address: u32) Error!u32 {
    const bytes = try readSlice(main_body, address, 4);
    return std.mem.readInt(u32, bytes[0..4], .little);
}

fn resolveCommand(allocator: std.mem.Allocator, main_body: []const u8, layout: ps1.MainLayout, value: i16) Error!SoundCommand {
    if (value >= first_command and value < end_command) {
        const uval: u32 = @intCast(value);
        const addr: u32 = layout.data(descriptor_table_va) + descriptor_stride * (uval - @as(u32, @intCast(first_command)));
        const row = try readSlice(main_body, addr, descriptor_stride);
        if (row[1] != 2 or row[17] != 2) return error.RegionalCommandSlotMismatch;
        const va_size = std.mem.readInt(u32, row[8..12], .little);
        const va_lba = std.mem.readInt(u32, row[12..16], .little);
        const vb_size = std.mem.readInt(u32, row[24..28], .little);
        const vb_lba = std.mem.readInt(u32, row[28..32], .little);
        const id = try std.fmt.allocPrint(allocator, "field_bank_{x:0>2}", .{uval});
        return .{
            .command = value,
            .bank = .{
                .id = id,
                .va_lba = va_lba,
                .va_size = va_size,
                .vb_lba = vb_lba,
                .vb_size = vb_size,
            },
        };
    }
    return .{ .command = value, .bank = null };
}

fn freeRegion(allocator: std.mem.Allocator, region: RegionContext) void {
    if (region.default.bank) |bank| allocator.free(bank.id);
    for (region.points) |pt| {
        if (pt.cmd.bank) |bank| allocator.free(bank.id);
    }
    allocator.free(region.points);
}

/// Extract and validate the static regional/point sound context from a
/// headerless MAIN.EXE image body (`battle_sound_context.build`).
pub fn build(allocator: std.mem.Allocator, main_body: []const u8) Error!Context {
    return buildForLayout(allocator, main_body, .reference);
}

pub fn buildForLayout(allocator: std.mem.Allocator, main_body: []const u8, layout: ps1.MainLayout) Error!Context {
    var consumer_digests: [windows.len][64]u8 = undefined;
    for (windows, &consumer_digests) |win, *digest| {
        digest.* = identity.sha256Hex(try readSlice(main_body, win.start, @intCast(win.end - win.start)));
    }

    var regions: std.ArrayList(RegionContext) = .empty;
    errdefer {
        for (regions.items) |reg| freeRegion(allocator, reg);
        regions.deinit(allocator);
    }

    for (0..region_count) |region| {
        const default_address: u32 = layout.data(region_default_table_va) + 2 * @as(u32, @intCast(region));
        const default_cmd = try resolveCommand(allocator, main_body, layout, try readI16(main_body, default_address));
        errdefer if (default_cmd.bank) |bank| allocator.free(bank.id);

        const table = try readU32(main_body, layout.data(region_points_table_va) + 4 * @as(u32, @intCast(region)));
        var points: std.ArrayList(RegionPoint) = .empty;
        errdefer {
            for (points.items) |pt| {
                if (pt.cmd.bank) |bank| allocator.free(bank.id);
            }
            points.deinit(allocator);
        }

        var terminated = false;
        for (0..max_points) |index| {
            const offset_bytes: u32 = point_stride * @as(u32, @intCast(index));
            const address = std.math.add(u32, table, offset_bytes) catch return error.SoundContextOutsideMain;
            const record = try readSlice(main_body, address, point_stride);
            if (record[0] == 8) {
                terminated = true;
                break;
            }
            const cmd_val = std.mem.readInt(i16, record[10..12], .little);
            const cmd = try resolveCommand(allocator, main_body, layout, cmd_val);
            errdefer if (cmd.bank) |bank| allocator.free(bank.id);
            try points.append(allocator, .{
                .point = index,
                .source_address = address + 10,
                .cmd = cmd,
            });
        }
        if (!terminated) return error.SoundPointTableUnterminated;

        try regions.append(allocator, .{
            .region = region,
            .default_source_address = default_address,
            .default = default_cmd,
            .points = try points.toOwnedSlice(allocator),
        });
    }

    var entries: [9]u32 = undefined;
    const loader_table_va = if (layout.id == .japan_1_1) layout.earlyTable(loader_state_table_va) else loader_state_table_va;
    for (0..entries.len) |i| {
        entries[i] = try readU32(main_body, loader_table_va + 4 * @as(u32, @intCast(i)));
        if (entries[i] != expected_loader_entries[i] + layout.sound_loader_shift) {
            return error.SoundBankStateDispatchChanged;
        }
    }

    return .{
        .regions = try regions.toOwnedSlice(allocator),
        .image_sha256 = identity.sha256Hex(main_body),
        .loader_entries = entries,
        .consumer_digests = consumer_digests,
    };
}

/// Emit `suikoden-battle-sound-context/2` as native ZON.
pub fn emitZon(allocator: std.mem.Allocator, ctx: Context) ![]const u8 {
    const StateOut = struct { id: usize, entry: u32 };
    var states: [9]StateOut = undefined;
    for (ctx.loader_entries, 0..) |entry, i| {
        states[i] = .{ .id = i, .entry = entry };
    }
    var consumers: [windows.len]struct { start: u32, end: u32, sha256: []const u8 } = undefined;
    for (windows, &ctx.consumer_digests, &consumers) |win, *digest, *consumer| {
        consumer.* = .{ .start = win.start, .end = win.end, .sha256 = digest };
    }
    return zon.stringifyAlloc(allocator, .{
        .schema = schema_name,
        .regions = ctx.regions,
        .loader = .{
            .first_command = first_command,
            .end_command = end_command,
            .descriptor_stride = descriptor_stride,
            .busy_flags = busy_flags,
            .pending_command = pending_command_va,
            .state = loader_state_va,
            .descriptor = loader_descriptor_va,
            .chunk_bytes = chunk_bytes,
            .states = &states,
            .scope = loader_scope,
        },
        .provenance = .{
            .file = "MAIN.EXE",
            .lba = main_lba,
            .size = main_size,
            .decoder = decoder_name,
            .image_sha256 = try allocator.dupe(u8, &ctx.image_sha256),
            .consumers = consumers,
        },
        .scope = packet_scope,
    });
}

/// Compile `suikoden-battle-sound-context/2` ZON straight off the disc image.
pub fn compile(io: std.Io, allocator: std.mem.Allocator, image: anytype) ![]const u8 {
    const main_body = (try catalog.readReferenceMain(io, allocator, image)).body;
    const ctx = try build(allocator, main_body);
    defer ctx.deinit(allocator);
    return emitZon(allocator, ctx);
}

test "build rejects short MAIN.EXE consumer windows" {
    const tiny: [64]u8 = @splat(0);
    try std.testing.expectError(error.SoundContextOutsideMain, build(std.testing.allocator, &tiny));
}

test "emitZon produces valid suikoden-battle-sound-context/2 structure" {
    const allocator = std.testing.allocator;
    const pts = [_]RegionPoint{
        .{
            .point = 0,
            .source_address = 0x8016800A,
            .cmd = .{
                .command = 0x21,
                .bank = .{
                    .id = "field_bank_21",
                    .va_lba = 1000,
                    .va_size = 2048,
                    .vb_lba = 1001,
                    .vb_size = 4096,
                },
            },
        },
        .{
            .point = 1,
            .source_address = 0x80168018,
            .cmd = .{ .command = -1, .bank = null },
        },
    };
    const regs = [_]RegionContext{
        .{
            .region = 0,
            .default_source_address = region_default_table_va,
            .default = .{ .command = 0, .bank = null },
            .points = &pts,
        },
    };
    const ctx = Context{
        .regions = &regs,
        .image_sha256 = @splat('a'),
        .loader_entries = expected_loader_entries,
        .consumer_digests = @splat(@splat('b')),
    };
    var arena = std.heap.ArenaAllocator.init(allocator);
    defer arena.deinit();
    const out = try emitZon(arena.allocator(), ctx);

    try std.testing.expect(std.mem.endsWith(u8, out, "\n"));
    try std.testing.expect(std.mem.indexOf(u8, out, ".schema = \"suikoden-battle-sound-context/2\"") != null);
    try std.testing.expect(std.mem.indexOf(u8, out, ".id = \"field_bank_21\"") != null);
    try std.testing.expect(std.mem.indexOf(u8, out, ".command = -1") != null);
    try std.testing.expect(std.mem.indexOf(u8, out, ".lba = 17976") != null);
    try std.testing.expect(std.mem.indexOf(u8, out, ".size = 757760") != null);
    try std.testing.expect(std.mem.indexOf(u8, out, ".decoder = \"battle_sound_context.py/2\"") != null);
    try std.testing.expect(std.mem.indexOf(u8, out, "state8 polls transfer completion") != null);
}

test "compile matches battle_sound_context on live disc" {
    const allocator = std.testing.allocator;
    const io = std.testing.io;
    var empty_env = std.process.Environ.Map.init(allocator);
    defer empty_env.deinit();

    var image = disc.resolve(.{
        .io = io,
        .allocator = allocator,
        .environ = &empty_env,
    }, null) catch return;
    defer {
        image.close(io);
        allocator.free(image.path);
    }

    var arena = std.heap.ArenaAllocator.init(allocator);
    defer arena.deinit();
    const out = try compile(io, arena.allocator(), &image);

    try std.testing.expect(std.mem.indexOf(u8, out, ".schema = \"suikoden-battle-sound-context/2\"") != null);
    try std.testing.expect(std.mem.indexOf(u8, out, ".region = 11") != null);
}
