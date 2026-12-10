const std = @import("std");
const field = @import("field");
const battle = @import("battle");
const journey = @import("journey");
const canonical = @import("canonical_fixtures.zig");
const allocator = std.testing.allocator;
const equal = std.testing.expectEqual;

pub const Fixtures = struct {
    package: field.ParsedPackage,
    content: battle.ParsedContent,
    data: journey.ParsedData,
    items: field.items.ParsedRules,
    inn: field.inn.Rules,
    pub fn init() !Fixtures {
        const package = try field.load(allocator, try canonical.episodeRoom());
        errdefer package.deinit();
        const content = try battle.load(allocator, @embedFile("fixtures/journey_battle.zon"));
        errdefer content.deinit();
        const data = try journey.load(allocator, try canonical.episodeJourney(), package.value, content.value);
        errdefer data.deinit();
        const items = try field.items.load(allocator, field.items.zon);
        errdefer items.deinit();
        return .{ .package = package, .content = content, .data = data, .items = items, .inn = field.inn.zon };
    }
    pub fn deinit(self: Fixtures) void {
        self.items.deinit();
        self.data.deinit();
        self.content.deinit();
        self.package.deinit();
    }
    pub fn session(self: Fixtures, members: []battle.Member) !journey.State {
        return journey.State.init(self.package.value, self.data.value, self.content.value, self.items.value, self.inn, members, .episode);
    }
};

pub fn confirm(state: *journey.State) void {
    if (state.field_state.dialogue) |*dialogue| dialogue.reveal_complete = true;
    _ = state.tick(.{ .field = .{ .action = true } }, .{ .confirm = true });
}

pub fn finishBattle(state: *journey.State) !void {
    for (0..40000) |_| {
        if (state.mode != .battle) break;
        if (state.combat.phase == .battle_menu) {
            for (0..3) |_| _ = state.tick(.{}, .{ .down = true });
            _ = state.tick(.{}, .{ .confirm = true });
        } else if (state.combat.phase == .confirm_round or state.combat.phase == .victory or state.combat.phase == .escaped) confirm(state) else _ = state.tick(.{}, .{});
    }
    try equal(.field, state.mode);
}

// Search the actual scene graph: separate forest branches reconnect through doorways.
pub fn walkToRoom(session: *journey.State, room_id: []const u8, target_x: i32, target_y: i32) !void {
    try settle(session);
    const package = session.package;
    var offsets: [33]usize = @splat(0);
    for (package.rooms, 0..) |room, i| offsets[i + 1] = offsets[i] + room.walkable.len;
    const count = offsets[package.rooms.len];
    const Step = struct { previous: usize, direction: field.Direction };
    const previous = try allocator.alloc(?Step, count);
    defer allocator.free(previous);
    @memset(previous, null);
    const queue = try allocator.alloc(usize, count);
    defer allocator.free(queue);
    const state = &session.field_state;
    const start = node(package, &offsets, state.room, state.x, state.y);
    const target = node(package, &offsets, package.roomIndex(room_id).?, target_x, target_y);
    previous[start] = .{ .previous = start, .direction = .down };
    queue[0] = start;
    var head: usize = 0;
    var tail: usize = 1;
    while (head < tail and previous[target] == null) : (head += 1) {
        const index = queue[head];
        var room_index: usize = 0;
        while (index >= offsets[room_index + 1]) room_index += 1;
        const room = package.rooms[room_index];
        const width: usize = @intCast(@divTrunc(room.width, 8));
        const local = index - offsets[room_index];
        const x: i32 = @intCast(local % width * 8);
        const y: i32 = @intCast(local / width * 8);
        for ([_]field.Point{ .{ .x = x, .y = y - 8 }, .{ .x = x, .y = y + 8 }, .{ .x = x - 8, .y = y }, .{ .x = x + 8, .y = y } }) |point| {
            if (!room.canStand(point.x, point.y)) continue;
            const direction: field.Direction = if (point.x < x) .left else if (point.x > x) .right else if (point.y < y) .up else .down;
            var next_room = room_index;
            var destination = point;
            for (room.exits) |exit| {
                if (exit.direction != null and exit.direction.? != direction) continue;
                if (point.x >= exit.x and point.x < exit.x + exit.w and point.y >= exit.y and point.y < exit.y + exit.h) {
                    next_room = package.roomIndex(exit.room).?;
                    destination = .{ .x = exit.spawn_x, .y = exit.spawn_y };
                    break;
                }
            }
            const next = node(package, &offsets, next_room, destination.x, destination.y);
            if (previous[next] != null) continue;
            previous[next] = .{ .previous = index, .direction = direction };
            queue[tail] = next;
            tail += 1;
        }
    }
    if (previous[target] == null) return error.NoRoute;
    var length: usize = 0;
    var cursor = target;
    while (cursor != start) : (cursor = previous[cursor].?.previous) {
        queue[length] = cursor;
        length += 1;
    }
    while (length > 0) {
        length -= 1;
        const next = queue[length];
        for (0..package.step_ticks) |_| _ = session.tick(.{ .field = .{ .direction = previous[next].?.direction } }, .{});
        try settle(session);
        try equal(next, node(package, &offsets, state.room, state.x, state.y));
    }
}

fn node(package: field.Package, offsets: []const usize, room: usize, x: i32, y: i32) usize {
    return offsets[room] + @as(usize, @intCast(@divTrunc(y, 8) * @divTrunc(package.rooms[room].width, 8) + @divTrunc(x, 8)));
}

pub fn settle(state: *journey.State) !void {
    var idle_checked = false;
    for (0..100) |_| {
        if (state.mode == .battle) {
            try finishBattle(state);
            continue;
        }
        if (state.field_state.dialogue != null) {
            confirm(state);
            continue;
        }
        if (state.field_state.rest_ticks > 0) {
            _ = state.tick(.{}, .{});
            continue;
        }
        if (!idle_checked) {
            _ = state.tick(.{}, .{});
            idle_checked = true;
            continue;
        }
        return;
    }
    return error.DidNotSettle;
}

pub fn spellIndex(state: battle.State, id: []const u8) usize {
    for (state.content.systems.?.spells, 0..) |spell, i| if (std.mem.eql(u8, spell.id, id)) return i;
    unreachable;
}

pub fn castNow(combat: *battle.State, actor: usize, spell: usize, target: usize) void {
    combat.phase = .resolving;
    combat.active = .{ .actor = actor, .target = target, .kind = .cast, .spell = spell };
    combat.action_ticks = combat.impactTick() - 1;
    combat.tick(.{});
}
