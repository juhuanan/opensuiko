//! Check the rooms named by the original field VM against the native package.
const std = @import("std");
const art = @import("area_art.zig");
const catalog = @import("catalog.zig");
const collision = @import("field_collision.zig");
const disc = @import("disc.zig");
const ps1 = @import("ps1_release.zig");
const region = @import("region.zig");
const world = @import("world_points.zig");
const zon = @import("zon_load");

const Room = struct {
    id: []const u8,
    width: u32,
    height: u32,
    walkable: []const u8,
    exits: []const struct { room: []const u8, world_entry: ?[]const u8 = null },
};
const Manifest = struct { cell_size: u8, rooms: []const Room };
const FieldCommand = struct {
    kind: @FieldType(@import("event_runtime").Command, "kind"),
    destination: ?[]const u8 = null,
    battle: ?[]const u8 = null,
    x: ?i32 = null,
    y: ?i32 = null,
};
const Program = struct { id: []const u8, commands: []const FieldCommand };
const FieldRoom = struct {
    room: []const u8,
    population: struct { entities: []const struct {
        source_order: usize,
        event: struct { status: enum { resolved, source_only }, program_id: ?[]const u8 = null },
    } },
    content: struct { programs: []const Program },

    fn programFor(room: FieldRoom, entity: usize) ?Program {
        for (room.population.entities) |record| {
            if (record.source_order != entity) continue;
            const binding = record.event;
            if (binding.status != .resolved) continue;
            const id = binding.program_id orelse return null;
            for (room.content.programs) |program| if (eql(program.id, id)) return program;
        }
        return null;
    }
};
const Area = struct {
    name: []const u8,
    path: []const u8,
    data: []const u8,
    regions: std.StaticBitSet(12) = .empty,
    rooms: [256]?*const Room = @splat(null),
};
const Site = struct { source: []const u8, entity: usize, pc: usize };
const Finding = struct {
    site: Site,
    kind: enum { missing_room, missing_field_transition, unbound_field_event, missing_world_entrance, unresolved, mapped_room, mode_handoff, blocked_dock_door, empty_first_tier_slot },
    target: []const u8,
};
const Group = struct { area: []const u8, rooms: []const u16 };
const Exit = struct { pc: usize, args: []const u8 };
const Frontier = struct { pc: usize, reason: []const u8 };
const Trace = struct { exits: []const Exit, frontier: []const Frontier };

fn traceStream(storage: std.mem.Allocator, scratch: std.mem.Allocator, bytes: []const u8, start: usize) !Trace {
    var pending: std.ArrayList(usize) = .empty;
    defer pending.deinit(scratch);
    var seen = std.AutoHashMap(usize, void).init(scratch);
    defer seen.deinit();
    var exits: std.ArrayList(Exit) = .empty;
    var frontier: std.ArrayList(Frontier) = .empty;
    try pending.append(scratch, start);
    while (pending.pop()) |pc| {
        if ((try seen.getOrPut(pc)).found_existing) continue;
        const args = region.traceFieldExit(scratch, bytes, pc, &pending) catch |err| switch (err) {
            error.OutOfMemory => return err,
            else => {
                try frontier.append(storage, .{ .pc = pc, .reason = @errorName(err) });
                continue;
            },
        };
        if (args) |operands| try exits.append(storage, .{ .pc = pc, .args = operands });
    }
    return .{ .exits = try exits.toOwnedSlice(storage), .frontier = try frontier.toOwnedSlice(storage) };
}

const Audit = struct {
    arena: std.mem.Allocator,
    dirs: world.Directories,
    areas: std.StringHashMap(*Area),
    rooms: std.StringHashMap(*const Room),
    field: std.StringHashMap(*const FieldRoom),
    // MAIN 0x8013C024..0x8013C06C indexes tier - 1 for tiers 1..3,
    // and index 2 for tier 4 and above.
    tier_bases: [3]u8,
    cell_size: u8,
    field_rooms: usize = 0,
    field_transitions: usize = 0,
    shared_transitions: usize = 0,
    same_room_placements: usize = 0,
    unbound: usize = 0,
    entrances: usize = 0,
    missing: usize = 0,
    unresolved: usize = 0,
    findings: std.ArrayList(Finding) = .empty,
    groups: std.ArrayList(Group) = .empty,

    fn add(self: *Audit, site: Site, kind: @FieldType(Finding, "kind"), target: []const u8) !void {
        try self.findings.append(self.arena, .{ .site = site, .kind = kind, .target = target });
        if (kind == .missing_room or kind == .missing_field_transition or kind == .missing_world_entrance) self.missing += 1;
        if (kind == .unresolved) self.unresolved += 1;
        if (kind == .unbound_field_event) self.unbound += 1;
    }

    fn checkRoom(self: *Audit, site: Site, target: *const Area, number: u8, source: ?SourceEvent) !void {
        if (target.rooms[number]) |room| {
            if (source) |event| try self.checkFieldCommand(site, room.id, .room_transition, event);
            return;
        }
        const id = try std.fmt.allocPrint(self.arena, "{s}_room_{d}", .{ target.name, number });
        if (site.pc == 0x49030 and site.entity == 19 and eql(site.source, "vb5bg_room_0") and eql(id, "vb5b2_room_5")) {
            for ([_][]const u8{ "vb5b3_room_0", "vb5c4_room_0" }) |room| {
                if (!self.rooms.contains(room)) try self.add(site, .missing_room, room);
                try self.checkFieldCommand(site, room, .room_transition, source.?);
            }
            return self.add(site, .mapped_room, id);
        }
        if (site.pc == 0x49D48 and site.entity == 10 and eql(site.source, "vb5cg_room_3") and eql(id, "vb9_room_1")) {
            if (!self.rooms.contains("vb9_room_0")) try self.add(site, .missing_room, "vb9_room_0");
            try self.checkFieldCommand(site, "vb9_room_0", .room_transition, source.?);
            return self.add(site, .mapped_room, id);
        }
        if (site.pc == 0x41B77 and site.entity == 0 and eql(site.source, "vac_room_15") and eql(id, "vz7_room_0")) {
            try self.checkFieldCommand(site, "ending:main", .battle, source.?);
            return self.add(site, .mode_handoff, "ending:main");
        }
        if (site.pc == 0x4CB49 and site.entity == 8 and eql(site.source, "vad_room_9") and eql(id, "vzv_room_0")) {
            try self.checkFieldCommand(site, "vzv_dir_194d8_1", .battle, source.?);
            return self.add(site, .mode_handoff, "vzv_dir_194d8_1");
        }
        if (site.pc == 0x1A34 and site.entity == 0 and eql(site.source, "vb5_room_0") and eql(id, "vb5_room_1") and
            try blockedDockDoor(self.arena, target, self.cell_size)) return self.add(site, .blocked_dock_door, id);
        return self.add(site, if (art.roomRecord(target.data, number) != null) .missing_room else .unresolved, id);
    }

    const SourceEvent = struct { entities: []const region.Entity, args: []const u8 };

    fn checkFieldCommand(self: *Audit, site: Site, target: []const u8, kind: @FieldType(FieldCommand, "kind"), event: SourceEvent) !void {
        self.field_transitions += 1;
        const room = self.field.get(site.source) orelse return self.add(site, .missing_field_transition, target);
        const entity = event.entities[site.entity];
        var bound = false;
        for (event.entities, 0..) |other, i| {
            // Parked duplicate actors can share the exact original action stream
            // with a placed actor. An unrelated doorway to the same room cannot stand in.
            if (i != site.entity and !(entity.x_half >= 254 and entity.y_half >= 254 and other.x_half < 254 and other.y_half < 254 and
                other.stream_offsets[2] == entity.stream_offsets[2])) continue;
            const program = room.programFor(i) orelse continue;
            bound = true;
            for (program.commands) |command| {
                if (command.kind != kind) continue;
                const id = (if (kind == .battle) command.battle else command.destination) orelse continue;
                if (eql(id, target)) {
                    if (i != site.entity) self.shared_transitions += 1;
                    return;
                }
            }
            if (kind != .room_transition or !eql(site.source, target)) continue;
            const transfer = try region.FieldTransfer.decode(event.args);
            if (transfer != .room) continue;
            const landing = transfer.room;
            for (program.commands) |command| {
                if (command.kind != .place_hero and command.kind != .align_hero) continue;
                if ((landing.x == 255 or command.x == @as(i32, landing.x) * self.cell_size) and
                    (landing.y == 255 or command.y == @as(i32, landing.y) * self.cell_size))
                {
                    self.same_room_placements += 1;
                    return;
                }
            }
        }
        try self.add(site, if (bound) .missing_field_transition else .unbound_field_event, target);
    }

    fn slot(self: *const Audit, reg: usize, point: usize) ?*Area {
        if (reg >= self.dirs.len or point >= self.dirs[reg].field_sources.len) return null;
        const file = self.dirs[reg].field_sources[point] orelse return null;
        return self.areas.get(std.fs.path.stem(file.path));
    }

    fn checkExit(self: *Audit, site: Site, source: *Area, event: SourceEvent) !void {
        const args = event.args;
        const transfer = try region.FieldTransfer.decode(args);
        if (transfer == .world) return;
        const room = transfer.room;
        switch (room.area) {
            .local => try self.checkRoom(site, source, room.number, event),
            .point => |point| {
                if (point.region) |reg| {
                    const area = self.slot(reg, point.index) orelse return self.add(site, .unresolved, "explicit region/point");
                    return self.checkRoom(site, area, room.number, event);
                }
                var origins = source.regions.iterator(.{});
                var previous: ?*Area = null;
                while (origins.next()) |reg| {
                    const area = self.slot(reg, point.index) orelse {
                        try self.add(site, .unresolved, "retained region/point");
                        continue;
                    };
                    if (area != previous) try self.checkRoom(site, area, room.number, event);
                    previous = area;
                }
            },
            .castle => |offset| for (self.tier_bases, 0..) |base, index| {
                const point = @as(usize, base) + offset;
                if (self.slot(1, point)) |area| {
                    try self.checkRoom(site, area, room.number, event);
                } else if (index == 0 and base == 32 and point < self.dirs[1].field_sources.len and
                    self.dirs[1].field_sources[point] == null and knownFirstTierSlot(site, args))
                {
                    try self.add(site, .empty_first_tier_slot, try std.fmt.allocPrint(self.arena, "world_b_point_{d}", .{point}));
                } else try self.add(site, .unresolved, "castle tier/point");
            },
        }
    }

    fn scanArea(self: *Audit, source: *Area, scratch: std.mem.Allocator) !void {
        var area_storage = std.heap.ArenaAllocator.init(scratch);
        defer area_storage.deinit();
        const alloc = area_storage.allocator();
        var cache = std.AutoHashMap(usize, Trace).init(alloc);
        var exits: [64]std.StaticBitSet(64) = @splat(.empty);
        const raw = source.data;
        const root = art.ptrAt(raw, 0);
        const table = if (root) |r| art.ptrAt(raw, r + 8) else null;
        const text = if (root) |r| art.ptrAt(raw, r + 20) else null;
        for (source.rooms, 0..) |packaged, n| {
            if (packaged == null and (n >= exits.len or table == null or
                (text != null and text.? > table.? and table.? + 16 * (n + 1) > text.?))) continue;
            const record = art.roomRecord(raw, @intCast(n)) orelse {
                if (packaged != null) return error.InvalidPackagedRoomRecord;
                continue;
            };
            if (packaged != null) self.field_rooms += 1;
            if (record.entity_count == 0) continue;
            const offset = record.entity_off orelse return error.InvalidEntityTable;
            if (offset + @as(usize, record.entity_count) * 24 > raw.len) {
                if (packaged != null) return error.InvalidEntityTable;
                continue;
            }
            const entities = try region.roomEntities(alloc, raw, .{
                .record_off = record.record_off,
                .section = record.section,
                .entity_off = offset,
                .entity_count = record.entity_count,
            });
            for (entities, 0..) |entity, e| {
                const start = entity.stream_offsets[2] orelse continue;
                const entry = try cache.getOrPut(start);
                if (!entry.found_existing) entry.value_ptr.* = try traceStream(alloc, scratch, raw, start);
                const trace = entry.value_ptr.*;
                if (packaged) |room| {
                    for (trace.frontier) |edge| try self.add(.{ .source = room.id, .entity = e, .pc = edge.pc }, .unresolved, edge.reason);
                    for (trace.exits) |exit| try self.checkExit(.{ .source = room.id, .entity = e, .pc = exit.pc }, source, .{ .entities = entities, .args = exit.args });
                } else {
                    for (trace.exits) |exit| {
                        if (exit.args[0] < exits.len and exit.args[0] != n and source.rooms[exit.args[0]] == null) exits[n].set(exit.args[0]);
                    }
                }
            }
        }
        var linked: std.ArrayList(u16) = .empty;
        for (exits, 0..) |targets, n| {
            var it = targets.iterator(.{});
            while (it.next()) |m| if (exits[m].isSet(n)) {
                try linked.append(self.arena, @intCast(n));
                break;
            };
        }
        if (linked.items.len != 0) try self.groups.append(self.arena, .{ .area = source.name, .rooms = try linked.toOwnedSlice(self.arena) });
    }

    fn scanWorld(self: *Audit) !void {
        for (self.dirs, 0..) |dir, reg| {
            const map = world.regionFor(reg) orelse continue;
            const room = self.rooms.get(map.roomId()) orelse return error.MissingPackagedWorldMap;
            for (dir.points, 0..) |point, index| {
                if (point.kind != .automatic and point.kind != .gated) continue;
                const x = point.camera.column;
                const y = point.camera.row;
                if ((x == 0 and y == 0) or (@as(u32, x) + 10) * self.cell_size >= room.width or
                    (@as(u32, y) + 10) * self.cell_size >= room.height) continue;
                const area = self.slot(reg, index) orelse continue;
                self.entrances += 1;
                const site: Site = .{ .source = room.id, .entity = index, .pc = point.source_offset };
                try self.checkRoom(site, area, point.room_number, null);
                const target = area.rooms[point.room_number] orelse continue;
                const id = try std.fmt.allocPrint(self.arena, "{s}_point_{d}", .{ room.id, index });
                for (room.exits) |exit| {
                    if (eql(exit.world_entry orelse continue, id) and eql(exit.room, target.id)) break;
                } else try self.add(site, .missing_world_entrance, target.id);
            }
        }
    }
};

fn eql(a: []const u8, b: []const u8) bool {
    return std.mem.eql(u8, a, b);
}

test "missing banquet warp fails even when the night room and another warp remain" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const hall = "vb5a1_room_0";
    const night = "vb5a2_room_4";
    var banquet = [_]FieldCommand{.{ .kind = .room_transition, .destination = night }};
    const field_room: FieldRoom = .{
        .room = hall,
        .population = .{ .entities = &.{
            .{ .source_order = 15, .event = .{ .status = .resolved, .program_id = "banquet" } },
            .{ .source_order = 16, .event = .{ .status = .resolved, .program_id = "other_event" } },
        } },
        .content = .{ .programs = &.{
            .{ .id = "banquet", .commands = &banquet },
            .{ .id = "other_event", .commands = &.{.{ .kind = .room_transition, .destination = night }} },
        } },
    };
    const room: Room = .{ .id = night, .width = 8, .height = 8, .walkable = "1", .exits = &.{} };
    var target: Area = .{ .name = "vb5a2", .path = "", .data = &.{} };
    target.rooms[4] = &room;
    var audit: Audit = .{
        .arena = a,
        .dirs = @splat(.{ .field_sources = &.{} }),
        .areas = .init(a),
        .rooms = .init(a),
        .field = .init(a),
        .tier_bases = .{ 0, 0, 0 },
        .cell_size = 8,
    };
    try audit.field.put(hall, &field_room);
    const entities: [17]region.Entity = @splat(.{ .id = 0, .flags = 0, .x_half = 0, .y_half = 0, .stream_offsets = .{ null, null, 0 } });
    const event: Audit.SourceEvent = .{ .entities = &entities, .args = &.{ 0xFC, 34, 4, 71, 15 } };
    const site: Site = .{ .source = hall, .entity = 15, .pc = 0x3AA22 };
    try audit.checkRoom(site, &target, 4, event);
    try std.testing.expectEqual(0, audit.missing);
    banquet[0] = .{ .kind = .end_stream };
    try audit.checkRoom(site, &target, 4, event);
    try std.testing.expectEqual(1, audit.missing);
    try std.testing.expectEqual(.missing_field_transition, audit.findings.items[0].kind);
    try std.testing.expectEqualStrings(night, audit.findings.items[0].target);
}

fn knownFirstTierSlot(site: Site, args: []const u8) bool {
    return ((eql(site.source, "vb7d_room_0") and ((site.entity == 3 and site.pc == 0xC247) or (site.entity == 5 and site.pc == 0xC2E3))) and
        std.mem.eql(u8, args, &.{ 0xFD, 3, 0, 32, 17 })) or
        (eql(site.source, "vb9_room_0") and site.entity == 3 and site.pc == 0x1EA45 and std.mem.eql(u8, args, &.{ 0xFD, 3, 2, 255, 255 })) or
        (eql(site.source, "vd7_room_0") and site.entity == 6 and site.pc == 0x29B19 and std.mem.eql(u8, args, &.{ 0xFD, 4, 0, 31, 25 }));
}

fn blockedDockDoor(allocator: std.mem.Allocator, area: *const Area, cell: u8) !bool {
    const room = area.rooms[0] orelse return false;
    const data = area.data;
    const section = art.sectionOffset(data, 0) orelse return false;
    const table = try region.roomTableOffset(data) orelse return false;
    const record = try region.roomRecord(data, 0) orelse return false;
    const entries = try region.roomEntities(allocator, data, record);
    if (entries.len == 0) return false;
    const door = entries[0];
    const predicate = door.stream_offsets[1] orelse return false;
    if (door.flags != 0 or door.id != 0 or door.stream_offsets[0] != null or door.stream_offsets[2] != 0x1A34 or
        !std.mem.startsWith(u8, data[predicate..], &.{ 0x0B, 16, 16, 0x0C, 21, 21, 6 }) or
        !std.mem.startsWith(u8, data[0x1A34..], &.{ 3, 1, 24, 76, 0xFD }) or
        table + 32 > data.len or data[table + 16 + 4] != 5 or data[table + 16 + 5] != 1 or art.sectionOffset(data, 1) != null) return false;
    const grid = try collision.loadGroundGrid(allocator, data, section);
    defer grid.deinit(allocator);
    if (room.width != grid.width * cell or room.height != grid.height * cell or room.walkable.len != grid.cells.len or grid.width <= 16 or grid.height <= 21) return false;
    return grid.cells[21 * grid.width + 16] == 0 and room.walkable[21 * grid.width + 16] == '0';
}

pub fn run(init: std.process.Init, arena: std.mem.Allocator, args: []const []const u8) !void {
    if (args.len != 1) return error.ExpectedPackageDirectory;
    const io = init.io;
    const dir = try std.Io.Dir.cwd().openDir(io, args[0], .{});
    defer dir.close(io);
    const bytes = try dir.readFileAlloc(io, "room.zon", arena, .limited(64 * 1024 * 1024));
    const manifest = try zon.parseFromSlice(Manifest, init.gpa, bytes, .{ .ignore_unknown_fields = true });
    defer manifest.deinit();
    const events = try dir.readFileAlloc(io, "battle/field_events.zon", arena, .limited(128 * 1024 * 1024));
    const packet = try zon.parseFromSlice(struct { rooms: []const FieldRoom }, init.gpa, events, .{ .ignore_unknown_fields = true });
    defer packet.deinit();
    if (manifest.value.cell_size != 8 or manifest.value.rooms.len == 0) return error.InvalidRoomManifest;
    var image = try disc.resolve(.{ .io = io, .allocator = arena, .environ = init.environ_map }, null);
    defer image.close(io);
    const entries = try catalog.readCatalog(io, arena, &image);
    const exe = try ps1.executables(io, arena, &image, entries);
    defer exe.deinit(arena);
    const main_layout = try ps1.MainLayout.forRelease(exe.profile.id);
    const room_layout = try ps1.RoomLayout.forRelease(exe.profile.id);
    const bases = try catalog.vword(exe.main.body, @import("items.zig").main_base, main_layout.lateData(0x801716D8));
    var audit: Audit = .{
        .arena = arena,
        .dirs = try world.decodeForLayout(arena, exe.main.body, entries, room_layout),
        .areas = .init(arena),
        .rooms = .init(arena),
        .field = .init(arena),
        .tier_bases = .{ @truncate(bases), @truncate(bases >> 8), @truncate(bases >> 16) },
        .cell_size = manifest.value.cell_size,
    };
    for (packet.value.rooms) |*room| {
        const entry = try audit.field.getOrPut(room.room);
        if (entry.found_existing) return error.DuplicateFieldEventRoom;
        entry.value_ptr.* = room;
    }
    var order: std.ArrayList(*Area) = .empty;
    for (audit.dirs, 0..) |directory, reg| for (directory.field_sources) |item| {
        const file = item orelse continue;
        const name = std.fs.path.stem(file.path);
        const entry = try audit.areas.getOrPut(name);
        if (!entry.found_existing) {
            const area = try arena.create(Area);
            area.* = .{
                .name = try std.ascii.allocLowerString(arena, name),
                .path = file.path,
                .data = try image.extract(io, arena, file.lba, file.size),
            };
            entry.value_ptr.* = area;
            try order.append(arena, area);
        } else if (!eql(entry.value_ptr.*.path, file.path)) return error.AmbiguousFieldArea;
        entry.value_ptr.*.regions.set(reg);
    };
    for (manifest.value.rooms) |*room| {
        const entry = try audit.rooms.getOrPut(room.id);
        if (entry.found_existing) return error.DuplicateRoom;
        entry.value_ptr.* = room;
        if (std.mem.startsWith(u8, room.id, "world_")) continue;
        const index = std.mem.lastIndexOf(u8, room.id, "_room_") orelse return error.InvalidRoomId;
        const stem = try std.ascii.allocUpperString(arena, room.id[0..index]);
        const area = audit.areas.get(stem) orelse return error.UnknownFieldArea;
        const n = try std.fmt.parseInt(u8, room.id[index + "_room_".len ..], 10);
        if (area.rooms[n] != null) return error.DuplicateRoom;
        area.rooms[n] = room;
    }
    for (order.items) |source| try audit.scanArea(source, init.gpa);
    try audit.scanWorld();
    var buffer: [4096]u8 = undefined;
    var stdout = std.Io.File.stdout().writerStreaming(io, &buffer);
    try std.zon.stringify.serialize(.{
        .field_rooms = audit.field_rooms,
        .field_transitions = audit.field_transitions,
        .same_room_placements = audit.same_room_placements,
        .shared_actor_transitions = audit.shared_transitions,
        .unbound_field_transfers = audit.unbound,
        .world_entrances = audit.entrances,
        .missing = audit.missing,
        .unresolved = audit.unresolved,
        .findings = audit.findings.items,
        .unpackaged_reciprocal_rooms = audit.groups.items,
    }, .{}, &stdout.interface);
    try stdout.interface.writeByte('\n');
    try stdout.interface.flush();
    if (audit.missing != 0 or audit.unresolved != 0 or audit.unbound != 0) return error.UnaccountedFieldDestinations;
}
