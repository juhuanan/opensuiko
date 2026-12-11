const std = @import("std");
const field = @import("field");
const journey = @import("journey");

pub fn currentRoomName(state: *const journey.State) []const u8 {
    return state.package.rooms[state.field_state.room].id;
}

pub fn setScenarioBit(state: *journey.State, byte_index: usize, mask: u8) void {
    state.field_state.progress.story.scenario.?.scenario[byte_index] |= mask;
    state.combat.progress.story.scenario.?.scenario[byte_index] |= mask;
}

pub fn scenarioBitSet(state: *const journey.State, byte_index: usize, mask: u8) bool {
    return (state.field_state.progress.story.scenario.?.scenario[byte_index] & mask) == mask and
        (state.combat.progress.story.scenario.?.scenario[byte_index] & mask) == mask;
}

pub fn drainFieldEventCursor(state: *journey.State, choices: []const u8, choice_cursor: *usize) !usize {
    return drainFieldEventObserving(state, choices, choice_cursor, &.{});
}

pub const ExpectedLine = struct { phrase: []const u8, seen: bool = false };

pub fn drainFieldEventObserving(state: *journey.State, choices: []const u8, choice_cursor: *usize, lines: []ExpectedLine) !usize {
    const start_cursor = choice_cursor.*;
    var ticks: usize = 0;
    var last_text: ?usize = null;
    while (state.field_event != null and state.mode == .field and state.party_selection == null) : (ticks += 1) {
        if (ticks >= 15000) return error.FieldEventTimeout;
        const owner = state.field_event.?;
        if (lines.len != 0) if (owner.session.text_job) |job| {
            if (last_text != job.text) {
                last_text = job.text;
                var buf: [256]u8 = undefined;
                var used: usize = 0;
                for (owner.binding.dialogue.texts[job.text].tokens) |token| {
                    const glyph = token.text orelse continue;
                    if (glyph.len > buf.len - used) break;
                    @memcpy(buf[used..][0..glyph.len], glyph);
                    used += glyph.len;
                }
                for (lines) |*line| if (std.mem.indexOf(u8, buf[0..used], line.phrase) != null) {
                    line.seen = true;
                };
            }
        };
        if (owner.session.instance) |instance| {
            if (instance.execution.wait) |wait| if (wait.kind == .choice) {
                const slot = instance.choiceBox(owner.binding.content) orelse return error.InvalidFieldChoices;
                const options = instance.choiceOptions(owner.binding.content) orelse return error.InvalidFieldChoices;
                if (owner.session.boxes[slot].phase != .open) {
                    _ = try state.tickWithFieldEvents(.{}, .{});
                    continue;
                }
                const target = if (choice_cursor.* < choices.len) choices[choice_cursor.*] else return error.UnexpectedFieldChoice;
                try std.testing.expect(target < options);
                if (instance.execution.choice != target) {
                    _ = try state.tickWithFieldEvents(.{ .field = .{ .menu_direction = .down } }, .{});
                } else {
                    choice_cursor.* += 1;
                    _ = try state.tickWithFieldEvents(.{ .field = .{ .action = true } }, .{});
                }
                continue;
            };
        }
        _ = try state.tickWithFieldEvents(.{ .field = .{ .action = (ticks & 1) == 0 } }, .{});
    }
    return choice_cursor.* - start_cursor;
}

pub fn drainFieldEvent(state: *journey.State, choices: []const u8) !usize {
    var cursor: usize = 0;
    const used = try drainFieldEventCursor(state, choices, &cursor);
    try std.testing.expectEqual(choices.len, cursor);
    return used;
}

pub fn walkStep(state: *journey.State, dir: field.Direction, choices: []const u8, choice_cursor: *usize) !bool {
    const prev_room = state.field_state.room;
    const prev_x = state.field_state.x;
    const prev_y = state.field_state.y;
    var event_ran = false;
    for (0..4) |_| {
        if (state.field_event != null and state.mode == .field) {
            event_ran = true;
            _ = try drainFieldEventCursor(state, choices, choice_cursor);
        }
        if (state.mode != .field or event_ran or state.field_state.room != prev_room or state.field_state.x != prev_x or state.field_state.y != prev_y) return event_ran;
        _ = try state.tickWithFieldEvents(.{ .field = .{ .direction = dir } }, .{});
        while (state.field_state.remaining > 0 or (state.field_event != null and state.mode == .field)) {
            if (state.field_event != null and state.mode == .field) {
                event_ran = true;
                _ = try drainFieldEventCursor(state, choices, choice_cursor);
            } else {
                _ = try state.tickWithFieldEvents(.{ .field = .{ .direction = dir } }, .{});
            }
            if (state.mode != .field or state.party_selection != null) return event_ran;
        }
        if (event_ran or state.field_state.room != prev_room or state.field_state.x != prev_x or state.field_state.y != prev_y) return event_ran;
    }
    return event_ran;
}

fn wanderingResidentAt(state: *const journey.State, point: field.Point) bool {
    const rooms = state.room_battles orelse return false;
    const binding = rooms.bindingFor(currentRoomName(state)) orelse return false;
    const visit = rooms.settledForVisit(binding, state.field_state.room_entries) orelse return false;
    return visit.state.occupiedByResident(binding.ordinary.?, point.x, point.y, null, true);
}

pub fn walkTo(allocator: std.mem.Allocator, state: *journey.State, target_room: ?[]const u8, target_x: i32, target_y: i32, choices: []const u8) !void {
    try navigate(allocator, state, target_room, target_x, target_y, choices, .wait);
}

fn navigate(allocator: std.mem.Allocator, state: *journey.State, target_room: ?[]const u8, target_x: i32, target_y: i32, choices: []const u8, wanderers: enum { wait, try_another_approach }) !void {
    errdefer std.debug.print("Navigation from {s} at ({d}, {d}) toward {?s} ({d}, {d})\n", .{
        currentRoomName(state), state.field_state.x, state.field_state.y, target_room, target_x, target_y,
    });
    // Finish an in-flight step and rest fades before planning from the settled cell.
    while (state.mode == .field and (state.field_state.remaining > 0 or state.field_state.rest_ticks > 0)) {
        _ = try state.tickWithFieldEvents(.{}, .{});
    }
    var choice_cursor: usize = 0;
    if (target_room) |want| {
        if (std.mem.eql(u8, currentRoomName(state), want) and state.field_state.x == target_x and state.field_state.y == target_y) {
            if (state.field_event != null) {
                choice_cursor += try drainFieldEvent(state, choices[choice_cursor..]);
            }
            try std.testing.expectEqual(choices.len, choice_cursor);
            return;
        }
    }

    const start_room_idx = state.field_state.room;
    const room = state.package.rooms[start_room_idx];
    const route_scripts = if (state.room_battles) |rooms|
        if (rooms.bindingFor(room.id) != null) rooms else null
    else
        null;
    const cols: usize = @intCast(@divTrunc(room.width, 8));
    const rows: usize = @intCast(@divTrunc(room.height, 8));
    const total = cols * rows;
    if (target_x < 0 or target_y < 0) return error.UnreachableTile;
    const goal_tx: usize = @intCast(@divTrunc(target_x, 8));
    const goal_ty: usize = @intCast(@divTrunc(target_y, 8));
    if (goal_tx >= cols or goal_ty >= rows) return error.UnreachableTile;
    const goal_idx = goal_ty * cols + goal_tx;

    const parent = try allocator.alloc(usize, total);
    defer allocator.free(parent);
    const move_dir = try allocator.alloc(u8, total);
    defer allocator.free(move_dir);
    const queue = try allocator.alloc(usize, total);
    defer allocator.free(queue);
    // Journey also tests resident occupancy when it attempts a step. Remember
    // rejected directions until a field event changes the room's population.
    const blocked = try allocator.alloc(std.EnumSet(field.Direction), total);
    defer allocator.free(blocked);
    @memset(blocked, .empty);

    const dx = [_]i32{ 0, 0, -1, 1 };
    const dy = [_]i32{ 1, -1, 0, 0 };
    const dirs = [_]field.Direction{ .down, .up, .left, .right };

    var wandering_block: ?field.Point = null;
    // A source stair route can require more than sixteen separate pushes.
    route: for (0..@min(total, 256)) |_| {
        const start_tx: usize = @intCast(@divTrunc(state.field_state.x, 8));
        const start_ty: usize = @intCast(@divTrunc(state.field_state.y, 8));
        if (start_tx >= cols or start_ty >= rows) return error.UnreachableTile;
        const start_idx = start_ty * cols + start_tx;
        const boat_story = if (room.boat_rapids != null and state.field_state.progress.story.scenario != null and
            state.field_state.progress.story.scenario.?.world_mode == 1)
            &state.field_state.progress.story.scenario.?
        else
            null;

        @memset(parent, std.math.maxInt(usize));
        var head: usize = 0;
        var tail: usize = 0;
        parent[start_idx] = start_idx;
        queue[tail] = start_idx;
        tail += 1;

        var exit_idx: ?usize = null;
        var exit_direction: field.Direction = .up;
        while (head < tail) {
            const cur = queue[head];
            head += 1;
            if (cur == goal_idx) break;
            const cx: i32 = @intCast(cur % cols);
            const cy: i32 = @intCast(cur / cols);
            for (dx, dy, 0..) |ox, oy, d| {
                if (blocked[cur].contains(dirs[d])) continue;
                var pushed: ?field.Point = null;
                if (route_scripts) |rooms| if (state.field_state.progress.story.scenario) |*story| {
                    pushed = rooms.ordinaryPushAt(room.id, story, @intCast(state.combat.partyCount()), &state.field_state.local_flags.values, state.field_state.progress.money, cx, cy, dirs[d]);
                    if (exit_idx == null and target_room != null) {
                        const destination = rooms.ordinaryTransitionAt(room.id, story, @intCast(state.combat.partyCount()), &state.field_state.local_flags.values, state.field_state.progress.money, cx, cy, if (state.field_state.world_context) |context| state.package.rooms[context.room].id else null, dirs[d]);
                        if (destination != null and std.mem.eql(u8, destination.?, target_room.?)) {
                            exit_idx = cur;
                            exit_direction = dirs[d];
                        }
                    }
                };
                const nx = if (pushed) |point| @divExact(point.x, 8) else cx + ox;
                const ny = if (pushed) |point| @divExact(point.y, 8) else cy + oy;
                if (nx < 0 or ny < 0 or nx >= cols or ny >= rows) continue;
                const nidx: usize = @intCast(@as(usize, @intCast(ny)) * cols + @as(usize, @intCast(nx)));
                const scenery = if (state.field_state.room_scenery) |*value| value else null;
                const cell_walkable = if (boat_story) |story|
                    room.boatPassage(nx * 8, ny * 8, story) == .open
                else
                    room.canStandWithScenery(scenery, nx * 8, ny * 8);
                const boundary_doorway = if (!cell_walkable and pushed == null and target_room != null and
                    (nx * 8 == room.width - 8 or ny * 8 == room.height - 8))
                    if (route_scripts) |rooms|
                        if (state.field_state.progress.story.scenario) |*story| blk: {
                            const retained = if (state.field_state.world_context) |context| state.package.rooms[context.room].id else null;
                            const dest = rooms.ordinaryTransitionAt(room.id, story, @intCast(state.combat.partyCount()), &state.field_state.local_flags.values, state.field_state.progress.money, nx, ny, retained, dirs[d]);
                            break :blk dest != null and std.mem.eql(u8, dest.?, target_room.?);
                        } else false
                    else
                        false
                else
                    false;
                if ((pushed == null and !cell_walkable and !boundary_doorway) or parent[nidx] != std.math.maxInt(usize)) continue;
                if (nidx != goal_idx) {
                    const px = nx * 8;
                    const py = ny * 8;
                    const hits_other_exit = for (room.exits) |ex| {
                        if (px >= ex.x and px < ex.x + ex.w and py >= ex.y and py < ex.y + ex.h) {
                            if (target_room == null or !std.mem.eql(u8, ex.room, target_room.?)) break true;
                        }
                    } else if (route_scripts) |rooms| blk: {
                        const story_ptr = &(state.field_state.progress.story.scenario orelse break :blk false);
                        if (rooms.ordinaryTransitionAt(room.id, story_ptr, @intCast(state.combat.partyCount()), &state.field_state.local_flags.values, state.field_state.progress.money, nx, ny, if (state.field_state.world_context) |context| state.package.rooms[context.room].id else null, dirs[d])) |dest| {
                            if (target_room == null or !std.mem.eql(u8, dest, target_room.?)) break :blk true;
                        }
                        break :blk false;
                    } else false;
                    if (hits_other_exit) continue;
                }
                parent[nidx] = cur;
                move_dir[nidx] = @intCast(d);
                queue[tail] = nidx;
                tail += 1;
            }
        }
        const use_exit = parent[goal_idx] == std.math.maxInt(usize);
        if (use_exit and exit_idx == null) {
            if (wanderers == .try_another_approach) return error.UnreachableTile;
            const point = wandering_block orelse return error.UnreachableTile;
            // A resident can take several hundred field ticks to leave a narrow passage.
            // On a 1-tile bridge, Hero can also block a near_home resident's only way
            // back inside its home radius; if waiting in place doesn't clear the block,
            // step away from the blocked cell so the resident can walk past.
            var cleared = false;
            for (0..600) |_| {
                if (!wanderingResidentAt(state, point)) {
                    cleared = true;
                    break;
                }
                _ = try state.tickWithFieldEvents(.{}, .{});
                if (state.field_event != null) _ = try drainFieldEventCursor(state, choices, &choice_cursor);
                if (state.mode != .field or state.party_selection != null or state.field_state.room != start_room_idx) break :route;
            }
            if (!cleared) {
                for (0..6) |_| {
                    const cur_x = state.field_state.x;
                    const cur_y = state.field_state.y;
                    var best_dir: ?field.Direction = null;
                    var best_dist: u32 = @abs(cur_x - point.x) + @abs(cur_y - point.y);
                    for (dx, dy, dirs) |ox, oy, dir| {
                        const nx = cur_x + ox * 8;
                        const ny = cur_y + oy * 8;
                        const scenery = if (state.field_state.room_scenery) |*value| value else null;
                        if (!room.canStandWithScenery(scenery, nx, ny)) continue;
                        if (wanderingResidentAt(state, .{ .x = nx, .y = ny })) continue;
                        const is_exit = for (room.exits) |ex| {
                            if (nx >= ex.x and nx < ex.x + ex.w and ny >= ex.y and ny < ex.y + ex.h) break true;
                        } else false;
                        if (is_exit) continue;
                        const dist = @abs(nx - point.x) + @abs(ny - point.y);
                        if (dist > best_dist) {
                            best_dist = dist;
                            best_dir = dir;
                        }
                    }
                    if (best_dir) |dir| {
                        _ = try walkStep(state, dir, choices, &choice_cursor);
                        if (state.mode != .field or state.party_selection != null or state.field_state.room != start_room_idx) break :route;
                    } else break;
                }
                for (0..12000) |_| {
                    if (!wanderingResidentAt(state, point)) break;
                    _ = try state.tickWithFieldEvents(.{}, .{});
                    if (state.field_event != null) _ = try drainFieldEventCursor(state, choices, &choice_cursor);
                    if (state.mode != .field or state.party_selection != null or state.field_state.room != start_room_idx) break :route;
                } else return error.UnreachableTile;
            }
            @memset(blocked, .empty);
            wandering_block = null;
            continue;
        }

        var steps: std.ArrayListUnmanaged(field.Direction) = .empty;
        defer steps.deinit(allocator);
        var cur = if (use_exit) exit_idx.? else goal_idx;
        while (cur != start_idx) {
            try steps.append(allocator, dirs[move_dir[cur]]);
            cur = parent[cur];
        }
        std.mem.reverse(field.Direction, steps.items);
        if (use_exit) try steps.append(allocator, exit_direction);

        var replan = false;
        for (steps.items, 0..) |dir, step_idx| {
            if (state.field_state.room != start_room_idx or state.mode != .field) break;
            if (target_room == null and state.field_state.x == target_x and state.field_state.y == target_y) break;
            const before = field.Point{ .x = state.field_state.x, .y = state.field_state.y };
            const event_ran = try walkStep(state, dir, choices, &choice_cursor);
            if (state.party_selection != null) return;
            if (event_ran) @memset(blocked, .empty);
            if (!event_ran and state.field_state.room == start_room_idx and state.mode == .field and state.party_selection == null and
                state.field_state.x == before.x and state.field_state.y == before.y)
            {
                const cell: usize = @intCast(@divExact(before.y, 8) * @as(i32, @intCast(cols)) + @divExact(before.x, 8));
                blocked[cell].insert(dir);
                const d = @backingInt(dir);
                const target = field.Point{ .x = before.x + dx[d] * 8, .y = before.y + dy[d] * 8 };
                if (wanderingResidentAt(state, target)) wandering_block = target;
                replan = true;
                break;
            }
            if (target_room) |want| {
                if (std.mem.eql(u8, currentRoomName(state), want) and state.field_event == null) break;
            }
            if (event_ran and state.mode == .field and state.field_state.room == start_room_idx) {
                if (target_room != null or (step_idx + 1 < steps.items.len and !(state.field_state.x == target_x and state.field_state.y == target_y))) {
                    replan = true;
                    break;
                }
            }
        }
        if (!replan) break;
    } else {
        std.debug.print("navigation replans exhausted: {s} at {d},{d} toward {?s} {d},{d}\n", .{ currentRoomName(state), state.field_state.x, state.field_state.y, target_room, target_x, target_y });
        return error.FieldEventTimeout;
    }
    if (target_room != null and state.mode == .field and state.field_state.room == start_room_idx and state.field_state.x == target_x and state.field_state.y == target_y and state.field_event == null) {
        // Reaching a doorway cell does not imply holding its source direction.
        var direction: ?field.Direction = null;
        if (route_scripts) |rooms| if (state.field_state.progress.story.scenario) |*story| {
            for (dirs) |held| {
                const destination = rooms.ordinaryTransitionAt(room.id, story, @intCast(state.combat.partyCount()), &state.field_state.local_flags.values, state.field_state.progress.money, @divTrunc(target_x, 8), @divTrunc(target_y, 8), if (state.field_state.world_context) |context| state.package.rooms[context.room].id else null, held) orelse continue;
                if (std.mem.eql(u8, destination, target_room.?)) {
                    direction = held;
                    break;
                }
            }
        };
        _ = try state.tickWithFieldEvents(.{ .field = .{ .direction = direction } }, .{});
    }
    if (state.field_event != null and state.mode == .field) {
        _ = try drainFieldEventCursor(state, choices, &choice_cursor);
    }
    if (state.mode == .field and state.party_selection == null) {
        try std.testing.expectEqual(choices.len, choice_cursor);
    }
}

pub fn talkToResident(allocator: std.mem.Allocator, state: *journey.State, entity: u8, choices: []const u8) !void {
    const rooms = state.room_battles.?;
    const binding = rooms.bindingFor(currentRoomName(state)) orelse return error.MissingResidentBinding;
    const program = binding.population.entities[entity].event.program_id orelse return error.MissingResidentInteraction;
    const room = state.package.rooms[state.field_state.room];
    const visit = rooms.settledForVisit(binding, state.field_state.room_entries) orelse return error.MissingResidentInteraction;
    for (0..64) |_| {
        const point = binding.interactionPosition(entity, &visit.state) orelse return error.MissingResidentInteraction;
        for (std.enums.values(field.Direction)) |direction| {
            const player = .{ .x = state.field_state.x, .y = state.field_state.y, .facing = direction };
            if (!field.interactionReaches(player, state.package, point.x, point.y)) continue;
            _ = try state.tickWithFieldEvents(.{ .field = .{ .action = true, .direction = direction } }, .{});
            if (state.field_event) |event| {
                try std.testing.expectEqualStrings(program, event.session.instance.?.program_id);
                _ = try drainFieldEvent(state, choices);
                return;
            }
        }
        var moved = false;
        for (std.enums.values(field.Direction)) |direction| {
            const offset = state.package.interaction_offsets[@backingInt(direction)];
            const x = point.x - offset.x;
            const y = point.y - offset.y;
            const scenery = if (state.field_state.room_scenery) |*value| value else null;
            if (!room.canStandWithScenery(scenery, x, y)) continue;
            navigate(allocator, state, null, x, y, &.{}, .try_another_approach) catch |err| switch (err) {
                error.UnreachableTile => continue,
                else => return err,
            };
            moved = true;
            break;
        }
        if (!moved) _ = try state.tickWithFieldEvents(.{}, .{});
    }
    return error.UnreachableResident;
}

pub fn interactFacing(state: *journey.State, facing: field.Direction, choices: []const u8) !void {
    errdefer std.debug.print("Interaction facing {s} in {s} at ({d}, {d})\n", .{
        @tagName(facing), currentRoomName(state), state.field_state.x, state.field_state.y,
    });
    _ = try state.tickWithFieldEvents(.{ .field = .{ .action = true, .direction = facing } }, .{});
    try std.testing.expect(state.field_event != null);
    _ = try drainFieldEvent(state, choices);
}

pub fn stepToCoord(state: *journey.State, dir: field.Direction) !void {
    var dummy: usize = 0;
    _ = try walkStep(state, dir, &.{}, &dummy);
}

pub fn enterCallbackRoom(state: *journey.State, room: []const u8, point: field.Point) !void {
    state.field_state.progress = state.combat.progress;
    state.field_state.enterRoom(state.package.roomIndex(room).?, point);
    state.enterEncounterRoom();
    try state.initializeRoomVisit();
}
