//! Native field-event compiler entry point.
const std = @import("std");
const cli_paths = @import("cli_paths.zig");
const disc = @import("disc.zig");
const catalog_reader = @import("catalog.zig");
const field = @import("field.zig");
const field_art_input = @import("field_art_input.zig");
const field_events = @import("field_events");
const zon_fmt = @import("zon_fmt.zig");
const zon_load = @import("zon_load");

pub fn run(init: std.process.Init, arena: std.mem.Allocator, args: []const []const u8) !void {
    const include_field = args.len == 5 and std.mem.eql(u8, args[0], "--export-translation");
    if (include_field or ((args.len == 3 or args.len == 4) and std.mem.eql(u8, args[0], "--export-item-translation"))) {
        const bytes = try std.Io.Dir.cwd().readFileAlloc(init.io, args[1], arena, .limited(field_events.BattleRooms.max_bytes));
        const packet = try zon_load.parseWire(field_events.BattleRooms.Packet, arena, bytes, .{});
        defer packet.deinit();
        try packet.value.validateSchemas();
        return @import("item_translation.zig").write(.{ .io = init.io, .allocator = arena, .environ = init.environ_map }, bytes, packet.value, if (include_field) args[4] else null, args[2], if (args.len >= 4) args[3] else null);
    }
    if ((args.len == 4 or args.len == 5) and (std.mem.eql(u8, args[0], "--bind-japanese-dialogue") or std.mem.eql(u8, args[0], "--japanese-field-index"))) {
        const ctx: disc.Context = .{ .io = init.io, .allocator = arena, .environ = init.environ_map };
        const bytes = try std.Io.Dir.cwd().readFileAlloc(init.io, args[2], arena, .limited(field_events.BattleRooms.max_bytes));
        const source = try zon_load.parseWire(field_events.BattleRooms.Packet, arena, bytes, .{});
        defer source.deinit();
        const pack = if (std.mem.eql(u8, args[0], "--japanese-field-index")) indexed: {
            if (args.len != 4) return error.InvalidArguments;
            break :indexed try @import("japanese_field_index.zig").compile(ctx, args[1], source.value, bytes);
        } else try @import("japanese_field_binding.zig").compile(ctx, args[1], source.value, bytes, if (args.len == 5) args[4] else null);
        _ = try cli_paths.writeFileIfChanged(init.io, args[3], try zon_fmt.stringifyCompactAlloc(arena, pack));
        return;
    }
    if (args.len == 3 and std.mem.eql(u8, args[0], "--export-ui-labels")) {
        const ctx: disc.Context = .{ .io = init.io, .allocator = arena, .environ = init.environ_map };
        return @import("ui_labels.zig").writeExplicit(ctx, args[1], args[2]);
    }
    if (args.len == 2 and std.mem.eql(u8, args[0], "--dialogue")) {
        const ctx: disc.Context = .{ .io = init.io, .allocator = arena, .environ = init.environ_map };
        var image = try disc.resolve(ctx, null);
        defer image.close(ctx.io);
        const entries = try catalog_reader.readCatalog(ctx.io, arena, &image);
        const packet = try @import("japanese_dialogue.zig").compile(ctx.io, arena, &image, entries);
        const result = try cli_paths.writeFileIfChanged(ctx.io, args[1], try zon_fmt.stringifyCompactAlloc(arena, packet));
        std.log.info("{t} field dialogue from {d} overlays at {s}", .{ result, packet.overlays.len, args[1] });
        return;
    }
    if (args.len >= 2 and (std.mem.eql(u8, args[0], "--field") or std.mem.eql(u8, args[0], "--field-blockers"))) {
        if (args.len > 4) return error.InvalidArguments;
        return compileFieldFromDisc(init, arena, args[1], if (args.len >= 3) args[2] else null, if (args.len == 4) args[3] else null, std.mem.eql(u8, args[0], "--field-blockers"));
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

fn compileFieldFromDisc(init: std.process.Init, arena: std.mem.Allocator, output_path: []const u8, art_path: ?[]const u8, policy_path: ?[]const u8, report_blockers: bool) !void {
    const ctx: disc.Context = .{ .io = init.io, .allocator = arena, .environ = init.environ_map };
    if (!std.mem.endsWith(u8, output_path, ".zon")) return error.FieldNativeOutputRequiresZonPath;
    const art = art_path orelse "../kit/work/build/canonical/canonical_field_art.zon";
    if (!std.mem.endsWith(u8, art, ".zon")) return error.FieldNativeOutputRequiresZonArt;
    const art_bytes = try std.Io.Dir.cwd().readFileAlloc(ctx.io, art, arena, .limited(16 * 1024 * 1024));
    const ledger_bytes = try std.Io.Dir.cwd().readFileAlloc(ctx.io, "assets/campaign_policies/item_shared_ledger.zon", arena, .limited(16 * 1024 * 1024));
    var image = try disc.resolve(ctx, null);
    defer image.close(ctx.io);
    const entries = try catalog_reader.readCatalog(ctx.io, arena, &image);
    const wheel_root = if (art_path != null) std.fs.path.dirname(art) orelse "../kit/work/build/canonical" else "../kit/work/build/canonical";
    const wheel = try field.loadWheelMedia(ctx.io, arena, wheel_root);
    const art_index = try field_art_input.load(arena, art_bytes);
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
    const packet = try field.compile(ctx.io, arena, &room_storage, &image, entries, art_index, ledger_bytes, wheel, toran_media, report_blockers);
    const encode_start = std.Io.Clock.awake.now(ctx.io);
    const payload = try fieldPacketZon(arena, packet, policy);
    const write_start = std.Io.Clock.awake.now(ctx.io);
    const result = try cli_paths.writeFileIfChanged(ctx.io, output_path, payload);
    _ = try @import("ui_labels.zig").writeIfLocalized(ctx.io, arena, &image, entries, payload, output_path);
    std.debug.print("Field packet ({d} rooms): compile {d} ms, ZON encoding and validation {d} ms, {s} {d} bytes in {d} ms\n", .{
        packet.rooms.len, compile_start.durationTo(encode_start).toMilliseconds(), encode_start.durationTo(write_start).toMilliseconds(),
        @tagName(result), payload.len,                                             write_start.durationTo(std.Io.Clock.awake.now(ctx.io)).toMilliseconds(),
    });
    var buffer: [256]u8 = undefined;
    var stdout = std.Io.File.stdout().writerStreaming(init.io, &buffer);
    try stdout.interface.print("field event packet compiled from the disc -> {s}\n", .{output_path});
    try stdout.interface.flush();
}
