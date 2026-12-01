//! Drive the same simulation boundary as the native frame loop from recorded inputs.
const std = @import("std");
const engine = @import("engine");
const journey = @import("journey");
const battle = @import("battle");
const field = @import("field");
const field_events = @import("field_events");

const zon = @import("zon_load");
const FieldPacket = field_events.BattleRooms.Packet;

const scenario_schema = "suikoden-simulation-replay/1";
const trace_schema = "suikoden-simulation-trace/1";
const diagnostic_schema = "suikoden-simulation-trace/2";
const max_ticks = 100_000;

const World = struct {
    room: field.Package,
    battle: battle.Content,
    journey: journey.Data,
    items: field.items.Rules,
    inn: field.inn.Rules,
    opening: @FieldType(engine.State.Start, "opening"),
    field_events: ?FieldPacket = null,
};

const Cue = struct { tick: u32, field: ?u16 = null, battle: ?u16 = null };
const Music = field.game_state.event_runtime.FieldMusic;
const Hash = std.crypto.hash.sha2.Sha256;

const Replay = struct {
    schema: []const u8,
    id: []const u8,
    seed: u64 = battle.trial_seed,
    steps: []const Step,

    const Step = struct {
        ticks: u32 = 1,
        input: journey.SimulationInput = .{},
        checkpoint: ?[]const u8 = null,
    };

    fn validate(self: Replay, allocator: std.mem.Allocator, every_tick: bool) !void {
        if (!std.mem.eql(u8, self.schema, scenario_schema)) return error.UnsupportedReplaySchema;
        if (self.id.len == 0 or self.steps.len == 0 or self.steps[self.steps.len - 1].checkpoint == null)
            return error.InvalidReplay;
        var ids: std.StringHashMapUnmanaged(void) = .empty;
        defer ids.deinit(allocator);
        try ids.put(allocator, "initial", {});
        var total: u64 = 0;
        for (self.steps) |step| {
            total += step.ticks;
            if (step.ticks == 0 or total > max_ticks) return error.InvalidReplayTickCount;
            if (step.checkpoint) |id| {
                if (id.len == 0 or (every_tick and std.mem.startsWith(u8, id, "tick_"))) return error.InvalidReplayCheckpoint;
                const entry = try ids.getOrPut(allocator, id);
                if (entry.found_existing) return error.DuplicateReplayCheckpoint;
            }
        }
    }
};

const Mark = struct { index: usize, value: u8 };

const Member = struct {
    id: []const u8,
    hp: u16,
    status: field.game_state.Status,
    level: u8,
    experience: u32,
    formation_slot: usize,
    inventory: field.items.Inventory,
    rune_charges: [4]u16,
};

const Dialogue = struct { speaker: []const u8, page: usize, text: []const u8, revealed: usize, phase: []const u8 };

const Battle = struct {
    encounter: []const u8,
    phase: battle.Phase,
    round: u32,
    menu_row: ?usize,
    enemy_hp: []const u16,
    reward_money: u32,
    drop: ?field.items.Stack,
};

const Action = struct {
    kind: []const u8,
    actor: ?Actor,
    target: ?Actor,
    retargeted_from: ?Actor,
    amount: u32,
    critical: bool,
};

const Command = struct { actor: ?Actor, target: ?Actor };

const Stats = struct { max_hp: u16, stats: battle.Stats };
const Menu = @FieldType(journey.State, "menu");
const Event = struct { instruction: u16, wait: ?field.game_state.event_runtime.Wait, pending_batch: bool };
const Requests = struct {
    script: ?std.meta.Tag(field_events.GameplayRequest),
    scripted_battle: ?[]const u8,
    service: ?field.ServiceRequest,
    checkpoint: ?field.CheckpointRequest,
    field_music: ?Music,
    party_selection: bool,
    item_overload: bool,
    dice: bool,
};
const Resolution = struct { command: ?Command, action: ?Action, rewards_committed: bool, rewards_ready: bool };
const Point = struct {
    id: []const u8,
    tick: u32,
    elapsed_ticks: u64,
    mode: journey.Mode,
    room: []const u8,
    position: @typeInfo(@TypeOf(field.State.position)).@"fn".return_type.?,
    facing: field.Direction,
    menu: struct { phase: @FieldType(Menu, "phase"), command: ?@FieldType(Menu, "selected") },
    dialogue: ?Dialogue,
    script: ?[]const u8,
    battle: ?Battle,
    story_flags: []const field.game_state.StoryFlag,
    scenario_marks: []const Mark,
    field_music: ?Music,
    sound_cues: []const Cue,
    money: u32,
    party: []const Member,
    next_random: [2]u32,
    party_stats: ?[]const Stats = null,
    event: ?Event = null,
    requests: ?Requests = null,
    battle_resolution: ?Resolution = null,
};
const Inputs = struct { world_sha256: []const u8, replay_sha256: []const u8, seed: u64 };
const Trace = struct { schema: []const u8, id: []const u8, inputs: ?Inputs = null, checkpoints: []const Point };

const TraceOutput = struct {
    writer: *std.Io.Writer,
    historical: ?std.json.Stringify = null,
    expected: ?Trace = null,
    index: usize = 0,

    fn begin(self: *TraceOutput, schema: []const u8, id: []const u8, inputs: ?Inputs) !void {
        if (self.expected) |expected| {
            if (!std.mem.eql(u8, schema, expected.schema) or !std.mem.eql(u8, id, expected.id)) return error.TraceIdentityMismatch;
            try std.testing.expectEqualDeep(expected.inputs, inputs);
        } else if (self.historical) |*json| {
            try json.beginObject();
            try json.objectField("schema");
            try json.write(schema);
            try json.objectField("id");
            try json.write(id);
            if (inputs) |value| {
                try json.objectField("inputs");
                try json.write(value);
            }
            try json.objectField("checkpoints");
            try json.beginArray();
        } else {
            try self.writer.writeAll(".{ .schema = ");
            try writeZon(self.writer, schema);
            try self.writer.writeAll(", .id = ");
            try writeZon(self.writer, id);
            if (inputs) |value| {
                try self.writer.writeAll(", .inputs = ");
                try writeZon(self.writer, value);
            }
            try self.writer.writeAll(", .checkpoints = .{\n");
        }
    }

    fn point(self: *TraceOutput, value: Point, dense: bool) !void {
        if (self.expected) |expected| {
            if (self.index >= expected.checkpoints.len) return error.UnexpectedCheckpoint;
            const original = expected.checkpoints[self.index];
            inline for (comptime std.meta.fieldNames(Point)) |key| {
                std.testing.expectEqualDeep(@field(original, key), @field(value, key)) catch {
                    std.log.err("{s} tick {d}, checkpoint {s} differs in {s}", .{ expected.id, value.tick, value.id, key });
                    return error.ReplayDivergence;
                };
            }
        } else if (self.historical) |*json| {
            try json.beginObject();
            inline for (comptime std.meta.fieldNames(Point)) |key| {
                if (dense or comptime !isDiagnostic(key)) {
                    try json.objectField(key);
                    try json.write(@field(value, key));
                }
            }
            try json.endObject();
        } else {
            try writeZon(self.writer, value);
            try self.writer.writeAll(",\n");
        }
        self.index += 1;
    }

    fn finish(self: *TraceOutput) !void {
        if (self.expected) |expected| {
            if (self.index != expected.checkpoints.len) return error.MissingCheckpoint;
        } else if (self.historical) |*json| {
            try json.endArray();
            try json.endObject();
            try self.writer.writeByte('\n');
        } else try self.writer.writeAll("} }\n");
        try self.writer.flush();
    }
};

fn isDiagnostic(key: []const u8) bool {
    for ([_][]const u8{ "party_stats", "event", "requests", "battle_resolution" }) |name|
        if (std.mem.eql(u8, key, name)) return true;
    return false;
}

fn writeZon(writer: *std.Io.Writer, value: anytype) !void {
    @setEvalBranchQuota(1_000_000);
    try std.zon.stringify.serializeArbitraryDepth(value, .{ .whitespace = false }, writer);
}

fn load(comptime T: type, arena: std.mem.Allocator, path: []const u8, bytes: []const u8) !T {
    if (std.mem.endsWith(u8, path, ".json")) return std.json.parseFromSliceLeaky(T, arena, bytes, .{});
    return zon.parseFromSliceLeaky(T, arena, bytes, .{});
}

pub fn main(init: std.process.Init) !void {
    const arena = init.arena.allocator();
    const args = try init.minimal.args.toSlice(arena);
    const verify = args.len == 5 and std.mem.eql(u8, args[1], "--verify");
    const every_tick = args.len == 4 and std.mem.eql(u8, args[3], "--every-tick");
    if (args.len != 3 and !every_tick and !verify) {
        std.debug.print("Usage: simulation-replay WORLD.zon REPLAY.zon [--every-tick] or --verify WORLD.zon REPLAY.zon EXPECTED.zon\n", .{});
        return error.InvalidArguments;
    }
    const dir = std.Io.Dir.cwd();
    const world_path = args[if (verify) @as(usize, 2) else 1];
    const replay_path = args[if (verify) @as(usize, 3) else 2];
    const world_bytes = try dir.readFileAlloc(init.io, world_path, arena, .limited(16 * 1024 * 1024));
    const replay_bytes = try dir.readFileAlloc(init.io, replay_path, arena, .limited(2 * 1024 * 1024));
    var buffer: [4096]u8 = undefined;
    var stdout = std.Io.File.stdout().writerStreaming(init.io, &buffer);
    const expected = if (verify) try load(Trace, arena, args[4], try dir.readFileAlloc(init.io, args[4], arena, .limited(64 * 1024 * 1024))) else null;
    const dense = if (expected) |trace| std.mem.eql(u8, trace.schema, diagnostic_schema) else every_tick;
    const world = try load(World, arena, world_path, world_bytes);
    const replay = try load(Replay, arena, replay_path, replay_bytes);
    try replay.validate(arena, dense);
    var output: TraceOutput = .{ .writer = &stdout.interface, .expected = expected };
    if (!verify and std.mem.endsWith(u8, replay_path, ".json")) output.historical = .{ .writer = &stdout.interface, .options = .{ .whitespace = .indent_2 } };
    try run(arena, world, replay, world_bytes, replay_bytes, dense, &output);
    if (expected) |trace| std.debug.print("PASS {s}: {d} checkpoints\n", .{ trace.id, trace.checkpoints.len });
}

fn run(allocator: std.mem.Allocator, world: World, replay: Replay, world_bytes: []const u8, replay_bytes: []const u8, every_tick: bool, output: *TraceOutput) !void {
    try world.inn.validate();

    var members: [battle.Party.roster_capacity]battle.Member = undefined;
    var state = try engine.State.init(world.room, world.journey, world.battle, world.items, world.inn, &members, .{ .opening = world.opening });
    defer state.releaseRestoredSave();
    state.combat.seed = replay.seed;
    state.combat.random = .init(replay.seed);
    const has_spells = if (world.battle.systems) |rules| rules.spells.len != 0 else false;
    if (world.field_events != null or has_spells) {
        state.combat.integration = .{ .host = try battle.IntegrationHost.init(allocator) };
    }
    if (world.field_events) |events| {
        state.room_battles = try field_events.BattleRooms.fromPacket(allocator, allocator, events, state.package);
        state.seedFieldStoryDefaults();
        try state.validateScenePartyChanges();
        try state.initializeRoomVisit();
    }
    var world_digest: [32]u8 = undefined;
    var replay_digest: [32]u8 = undefined;
    Hash.hash(world_bytes, &world_digest, .{});
    Hash.hash(replay_bytes, &replay_digest, .{});
    try output.begin(if (every_tick) diagnostic_schema else trace_schema, replay.id, if (every_tick) .{
        .world_sha256 = &std.fmt.bytesToHex(world_digest, .lower),
        .replay_sha256 = &std.fmt.bytesToHex(replay_digest, .lower),
        .seed = replay.seed,
    } else null);
    try checkpoint(output, &state, "initial", 0, &.{}, every_tick, null);

    var tick: u32 = 0;
    var cues: std.ArrayList(Cue) = .empty;
    for (replay.steps) |step| {
        for (0..step.ticks) |offset| {
            tick += 1;
            var input = step.input;
            input.dice_music_ready = state.preTickDiceMusic(input.menu);
            const update = state.advanceSimulation(input) catch |err| {
                std.debug.print("Simulation failed at tick {d} ({s}): {s}\n", .{ tick, @tagName(state.mode), @errorName(err) });
                return err;
            };
            if (update.field_music) |music| try state.completeFieldMusic(music);
            if (update.sounds.field) |cue| try cues.append(allocator, .{ .tick = tick, .field = cue });
            for (update.sounds.battle) |cue| try cues.append(allocator, .{ .tick = tick, .battle = cue.id });
            switch (update.menu_effect) {
                .save, .load, .inspect_saves, .new_game => {
                    std.debug.print("Unsupported host effect at tick {d}: {s}\n", .{ tick, @tagName(update.menu_effect) });
                    return error.UnsupportedReplayHostEffect;
                },
                else => {},
            }
            if (every_tick) {
                var name: [32]u8 = undefined;
                const label = if (offset + 1 == step.ticks) step.checkpoint else null;
                try checkpoint(output, &state, label orelse try std.fmt.bufPrint(&name, "tick_{d}", .{tick}), tick, cues.items, true, update.field_music);
                cues.clearRetainingCapacity();
            }
        }
        if (!every_tick) if (step.checkpoint) |id| {
            try checkpoint(output, &state, id, tick, cues.items, false, null);
            cues.clearRetainingCapacity();
        };
    }
    try output.finish();
}

fn checkpoint(output: *TraceOutput, state: *const engine.State, id: []const u8, tick: u32, cues: []const Cue, every_tick: bool, music_request: ?Music) !void {
    const world = &state.field_state;
    const room = state.package.rooms[world.room];
    const combat = &state.combat;
    const progress = state.progress();
    var flags: [std.meta.fieldNames(field.game_state.StoryFlag).len]field.game_state.StoryFlag = undefined;
    var flag_count: usize = 0;
    for (std.enums.values(field.game_state.StoryFlag)) |flag| {
        if (!progress.story.has(flag)) continue;
        flags[flag_count] = flag;
        flag_count += 1;
    }
    var marks: [240]Mark = undefined;
    var mark_count: usize = 0;
    if (progress.story.scenario) |scenario| {
        for (scenario.scenario, 0..) |value, index| {
            if (value == 0) continue;
            marks[mark_count] = .{ .index = index, .value = value };
            mark_count += 1;
        }
    }

    var party: [6]Member = undefined;
    for (progress.party.items(), 0..) |member, i| {
        party[i] = .{
            .id = member.id,
            .hp = member.hp,
            .status = member.status,
            .level = combat.characterAt(i).level,
            .experience = combat.characterAt(i).experience,
            .formation_slot = combat.formationSlot(i),
            .inventory = member.inventory,
            .rune_charges = member.rune_charges,
        };
    }

    const dialogue: ?Dialogue = if (world.dialogue) |d| blk: {
        const pages = d.pages(room);
        const text = if (d.page < pages.len) pages[d.page] else "";
        break :blk .{ .speaker = d.name(room), .page = d.page, .text = text, .revealed = d.revealedLength(text.len, world.scene_ticks), .phase = @tagName(d.phase) };
    } else null;

    const encounter: ?Battle = if (state.mode == .battle or state.mode == .defeat) .{
        .encounter = combat.content.encounters[combat.encounter].id,
        .phase = combat.phase,
        .round = combat.round,
        .menu_row = if (combat.phase == .battle_menu) combat.selection else null,
        .enemy_hp = combat.enemy_hp[0..combat.enemyCount()],
        .reward_money = combat.reward_money,
        .drop = combat.dropped_item,
    } else null;

    // Observe the next values without advancing the live random stream.
    var random = combat.random;
    const rng_probe = random.random();
    const next_random = [2]u32{ rng_probe.int(u32), rng_probe.int(u32) };
    var point: Point = .{
        .id = id,
        .tick = tick,
        .elapsed_ticks = state.elapsed_ticks,
        .mode = state.mode,
        .room = room.id,
        .position = world.position(state.package),
        .facing = world.facing,
        .menu = .{ .phase = state.menu.phase, .command = if (state.menu.phase == .root) state.menu.selected else null },
        .dialogue = dialogue,
        .script = if (state.field_event) |event| if (event.session.instance) |instance| instance.program_id else null else null,
        .battle = encounter,
        .story_flags = flags[0..flag_count],
        .scenario_marks = marks[0..mark_count],
        .field_music = world.music,
        .sound_cues = cues,
        .money = progress.money,
        .party = party[0..progress.party.len],
        .next_random = next_random,
    };
    var stats: [6]Stats = undefined;
    if (every_tick) fillDiagnostics(&point, &stats, state, music_request);
    try output.point(point, every_tick);
}

const Actor = struct {
    side: enum { party, enemy },
    slot: usize,
    id: []const u8,

    fn fromIndex(combat: *const battle.State, index: usize) ?Actor {
        if (index < combat.partyCount()) return .{ .side = .party, .slot = index, .id = combat.progress.party.at(index).id };
        const enemy = index - combat.partyCount();
        if (enemy >= combat.enemyCount()) return null;
        return .{ .side = .enemy, .slot = enemy, .id = combat.enemy(enemy).id };
    }
};

fn fillDiagnostics(point: *Point, stats: *[6]Stats, state: *const engine.State, music_request: ?Music) void {
    const combat = &state.combat;
    const world = &state.field_state;
    const in_combat = state.mode == .battle or state.mode == .defeat;
    for (state.progress().party.items(), 0..) |member, index| {
        stats[index] = .{ .max_hp = member.max_hp, .stats = combat.stats(index) };
    }
    point.party_stats = stats[0..state.progress().party.len];

    const Instance = field.game_state.event_runtime.Instance;
    const instance: ?*const Instance = if (state.field_event) |event|
        if (event.session.instance) |*active| active else null
    else
        null;
    point.event = if (instance) |event| .{
        .instruction = event.execution.pc,
        .wait = event.execution.wait,
        .pending_batch = event.pending != null,
    } else null;

    const Request = std.meta.Tag(field_events.GameplayRequest);
    const request: ?Request = if (state.field_event) |event|
        if (event.session.queuedGameplayRequest(event.binding.*)) |queued| std.meta.activeTag(queued) else null
    else
        null;
    point.requests = .{
        .script = request,
        .scripted_battle = if (state.scripted_battle) |fight| fight.request.id else null,
        .service = world.pending_service,
        .checkpoint = world.pending_checkpoint,
        .field_music = music_request,
        .party_selection = state.party_selection != null,
        .item_overload = state.item_overload != null,
        .dice = state.dice_game != null,
    };

    const action: ?Action = if (in_combat and combat.active != null) blk: {
        const active = combat.active.?;
        break :blk .{
            .kind = @tagName(active.kind),
            .actor = Actor.fromIndex(combat, active.actor),
            .target = Actor.fromIndex(combat, active.target),
            .retargeted_from = if (active.retargeted_from) |actor| Actor.fromIndex(combat, actor) else null,
            .amount = active.amount,
            .critical = active.critical,
        };
    } else null;
    const command: ?Command = if (in_combat) switch (combat.phase) {
        .command, .target, .rune_target, .item, .item_target, .spell, .spell_target, .unite_target => .{
            .actor = Actor.fromIndex(combat, combat.actor),
            .target = if (combat.selectedTargetActor()) |target| Actor.fromIndex(combat, target) else null,
        },
        else => null,
    } else null;
    point.battle_resolution = if (in_combat) .{
        .command = command,
        .action = action,
        .rewards_committed = combat.rewards_committed,
        .rewards_ready = combat.phase == .victory and combat.rewardReady(),
    } else null;
}

test "diagnostic replay rejects zero or excessive ticks and colliding checkpoint names" {
    var fixture: Replay = .{ .id = "test", .schema = scenario_schema, .steps = &.{.{ .checkpoint = "done", .ticks = 0 }} };
    try std.testing.expectError(error.InvalidReplayTickCount, fixture.validate(std.testing.allocator, true));
    fixture.steps = &.{.{ .checkpoint = "done", .ticks = max_ticks + 1 }};
    try std.testing.expectError(error.InvalidReplayTickCount, fixture.validate(std.testing.allocator, true));
    fixture.steps = &.{.{ .checkpoint = "initial" }};
    try std.testing.expectError(error.DuplicateReplayCheckpoint, fixture.validate(std.testing.allocator, true));
    fixture.steps = &.{.{ .checkpoint = "tick_1" }};
    try std.testing.expectError(error.InvalidReplayCheckpoint, fixture.validate(std.testing.allocator, true));
}
