//! Native field-event compiler entry point.
const std = @import("std");
const disc = @import("disc.zig");
const catalog_reader = @import("catalog.zig");
const field = @import("field.zig");
const field_art_input = @import("field_art_input.zig");
const field_ast = @import("field_ast.zig");
const field_events = @import("field_events");
const zon_fmt = @import("zon_fmt.zig");
const zon_load = @import("zon_load");

pub fn main(init: std.process.Init) !void {
    const arena = init.arena.allocator();
    const args = try init.minimal.args.toSlice(arena);
    return run(init, arena, args);
}

pub fn run(init: std.process.Init, arena: std.mem.Allocator, args: []const []const u8) !void {
    if (args.len == 5 and std.mem.eql(u8, args[1], "--bind-japanese-dialogue")) {
        const ctx: disc.Context = .{ .io = init.io, .allocator = arena, .environ = init.environ_map };
        const bytes = try std.Io.Dir.cwd().readFileAlloc(init.io, args[3], arena, .limited(field_events.BattleRooms.max_bytes));
        const source = try zon_load.parseWire(field_events.BattleRooms.Packet, arena, bytes, .{});
        defer source.deinit();
        const pack = try @import("japanese_field_binding.zig").compile(ctx, args[2], source.value, bytes);
        _ = try writeFieldZon(init.io, args[4], try zon_fmt.stringifyCompactAlloc(arena, pack));
        return;
    }
    if (args.len == 3 and std.mem.eql(u8, args[1], "--dialogue")) {
        const ctx: disc.Context = .{ .io = init.io, .allocator = arena, .environ = init.environ_map };
        var image = try disc.resolve(ctx, null);
        defer image.close(ctx.io);
        const entries = try catalog_reader.readCatalog(ctx.io, arena, &image);
        const packet = try @import("japanese_dialogue.zig").compile(ctx.io, arena, &image, entries);
        const result = try writeFieldZon(ctx.io, args[2], try zon_fmt.stringifyCompactAlloc(arena, packet));
        std.log.info("{t} field dialogue from {d} overlays at {s}", .{ result, packet.overlays.len, args[2] });
        return;
    }
    if (args.len == 4 and std.mem.eql(u8, args[1], "--field-zon")) {
        return lowerFieldPacket(init, arena, args[2], args[3]);
    }
    if (args.len >= 3 and (std.mem.eql(u8, args[1], "--field") or std.mem.eql(u8, args[1], "--field-blockers"))) {
        if (args.len > 5) return error.InvalidArguments;
        return compileFieldFromDisc(init, arena, args[2], if (args.len >= 4) args[3] else null, if (args.len == 5) args[4] else null, std.mem.eql(u8, args[1], "--field-blockers"));
    }
    return error.InvalidArguments;
}

const FieldPackagePolicy = struct {
    authored_toran_intruder: bool = false,
    opening_route: field_events.BattleRooms.OpeningRoute,
    opening_battles: []const field_events.BattleRooms.ProgramRef,
    opening_world_exits: []const field_events.BattleRooms.ProgramRef,
};

fn fieldPacketZon(arena: std.mem.Allocator, compiled: field_events.BattleRooms.Packet, policy: ?FieldPackagePolicy) ![]const u8 {
    try compiled.validateSchemas();
    var packet = compiled;
    if (policy) |rules| {
        for ([_][]const field_events.BattleRooms.ProgramRef{ rules.opening_battles, rules.opening_world_exits }) |refs| {
            for (refs) |ref| {
                for (packet.rooms) |room| {
                    if (!std.mem.eql(u8, room.room, ref.room)) continue;
                    for (room.content.programs) |program| {
                        if (std.mem.eql(u8, program.id, ref.program)) break;
                    } else return error.MissingFieldPolicyProgram;
                    break;
                } else return error.MissingFieldPolicyRoom;
            }
        }
        packet.opening_route = rules.opening_route;
        packet.opening_battles = rules.opening_battles;
        packet.opening_world_exits = rules.opening_world_exits;
    }
    const zon = try zon_fmt.stringifyCompactAlloc(arena, packet);
    const reparsed = try zon_load.parseWire(field_events.BattleRooms.Packet, arena, zon, .{});
    defer reparsed.deinit();
    if (reparsed.value.rooms.len != packet.rooms.len) return error.FieldZonRoundTrip;
    for (reparsed.value.rooms) |room| {
        room.content.validate() catch |err| {
            std.log.err("field programs in room {s} failed validation: {t}", .{ room.room, err });
            return err;
        };
    }
    return zon;
}

fn writeFieldZon(io: std.Io, path: []const u8, payload: []const u8) !enum { reused, wrote } {
    const dir = std.Io.Dir.cwd();
    const existing = dir.openFile(io, path, .{}) catch |err| switch (err) {
        error.FileNotFound => null,
        else => return err,
    };
    if (existing) |file| {
        defer file.close(io);
        if (try file.length(io) == payload.len) {
            var buffer: [128 * 1024]u8 = undefined;
            var pos: usize = 0;
            while (pos < payload.len) {
                const chunk = buffer[0..@min(buffer.len, payload.len - pos)];
                if (try file.readPositionalAll(io, chunk, pos) != chunk.len or !std.mem.eql(u8, chunk, payload[pos..][0..chunk.len])) break;
                pos += chunk.len;
            } else return .reused;
        }
    }
    var atomic = try dir.createFileAtomic(io, path, .{ .replace = true });
    defer atomic.deinit(io);
    try atomic.file.writeStreamingAll(io, payload);
    try atomic.replace(io);
    return .wrote;
}

fn lowerFieldPacket(init: std.process.Init, arena: std.mem.Allocator, input: []const u8, output: []const u8) !void {
    const ctx: disc.Context = .{ .io = init.io, .allocator = arena, .environ = init.environ_map };
    const bytes = try std.Io.Dir.cwd().readFileAlloc(ctx.io, input, arena, .limited(64 * 1024 * 1024));
    const parsed = try std.json.parseFromSlice(std.json.Value, arena, bytes, .{});
    defer parsed.deinit();
    const packet = try field_ast.lower(field_events.BattleRooms.Packet, arena, parsed.value);
    const zon = try fieldPacketZon(arena, packet, null);
    var file = try std.Io.Dir.cwd().createFile(ctx.io, output, .{});
    defer file.close(ctx.io);
    try file.writeStreamingAll(ctx.io, zon);
    var buffer: [256]u8 = undefined;
    var stdout = std.Io.File.stdout().writerStreaming(init.io, &buffer);
    try stdout.interface.print("field packet lowered to ZON -> {s}\n", .{output});
    try stdout.interface.flush();
}

fn compileFieldFromDisc(init: std.process.Init, arena: std.mem.Allocator, output_path: []const u8, art_path: ?[]const u8, policy_path: ?[]const u8, report_blockers: bool) !void {
    const ctx: disc.Context = .{ .io = init.io, .allocator = arena, .environ = init.environ_map };
    const zon_only = std.mem.endsWith(u8, output_path, ".zon");
    const art = art_path orelse if (zon_only) "../kit/work/build/canonical/canonical_field_art.zon" else "../kit/work/build/opening/canonical_field_art.json";
    const native_art = std.mem.endsWith(u8, art, ".zon");
    if (zon_only and !native_art) return error.FieldNativeOutputRequiresZonArt;
    const art_bytes = try std.Io.Dir.cwd().readFileAlloc(ctx.io, art, arena, .limited(16 * 1024 * 1024));
    const ledger_bytes = try std.Io.Dir.cwd().readFileAlloc(ctx.io, "assets/campaign_policies/item_shared_ledger.zon", arena, .limited(16 * 1024 * 1024));
    var image = try disc.resolve(ctx, null);
    defer image.close(ctx.io);
    const entries = try catalog_reader.readCatalog(ctx.io, arena, &image);
    const wheel_root = if (art_path != null) std.fs.path.dirname(art) orelse "../kit/work/build/canonical" else "../kit/work/build/canonical";
    const wheel = try field.loadWheelMedia(ctx.io, arena, wheel_root, !zon_only);
    const art_index = try field_art_input.load(arena, art_bytes, native_art);
    if (policy_path != null and !zon_only) return error.FieldPolicyRequiresZonOutput;
    const policy = if (policy_path) |path| try zon_load.parseFromSliceLeaky(
        FieldPackagePolicy,
        arena,
        try std.Io.Dir.cwd().readFileAlloc(ctx.io, path, arena, .limited(64 * 1024)),
        .{},
    ) else null;
    const toran_media = if (policy) |rules| rules.authored_toran_intruder else false;
    if (toran_media and !try field.hasToranIntruderMedia(ctx.io, arena, wheel_root)) return error.MissingAuthoredToranMedia;
    const compile_start = std.Io.Clock.awake.now(ctx.io);
    var room_storage: field.RoomStorage = .{ .gpa = init.gpa };
    defer room_storage.deinit();
    const legacy = if (!zon_only) try field.compileLegacy(ctx.io, arena, &room_storage, &image, entries, art_index, ledger_bytes, wheel, report_blockers) else null;
    const packet = if (legacy) |output| output.packet else try field.compile(ctx.io, arena, &room_storage, &image, entries, art_index, ledger_bytes, wheel, toran_media, report_blockers);
    const encode_start = std.Io.Clock.awake.now(ctx.io);
    const payload = if (legacy) |output| output.json else try fieldPacketZon(arena, packet, policy);
    const write_start = std.Io.Clock.awake.now(ctx.io);
    if (zon_only) {
        const result = try writeFieldZon(ctx.io, output_path, payload);
        std.debug.print("Field packet ({d} rooms): compile {d} ms, ZON encoding and validation {d} ms, {s} {d} bytes in {d} ms\n", .{
            packet.rooms.len, compile_start.durationTo(encode_start).toMilliseconds(), encode_start.durationTo(write_start).toMilliseconds(),
            @tagName(result), payload.len,                                             write_start.durationTo(std.Io.Clock.awake.now(ctx.io)).toMilliseconds(),
        });
    } else {
        const file = try std.Io.Dir.cwd().createFile(ctx.io, output_path, .{});
        defer file.close(ctx.io);
        try file.writeStreamingAll(ctx.io, payload);
        try file.writeStreamingAll(ctx.io, "\n");
    }
    if (std.mem.endsWith(u8, output_path, ".json")) {
        const zon = try fieldPacketZon(arena, packet, null);
        const zon_path = try std.fmt.allocPrint(arena, "{s}.zon", .{output_path[0 .. output_path.len - 5]});
        var zon_file = try std.Io.Dir.cwd().createFile(ctx.io, zon_path, .{});
        defer zon_file.close(ctx.io);
        try zon_file.writeStreamingAll(ctx.io, zon);
    }
    var buffer: [256]u8 = undefined;
    var stdout = std.Io.File.stdout().writerStreaming(init.io, &buffer);
    try stdout.interface.print("field event packet compiled from the disc -> {s}\n", .{output_path});
    try stdout.interface.flush();
}
