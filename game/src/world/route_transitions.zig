const std = @import("std");
const validation = @import("validation");
const event_runtime = @import("event_runtime");
const coordinates = @import("route_coordinates");

pub const schema = "suikoden-route-transitions/1";
pub const max_json_bytes = 1024 * 1024;
pub const max_routes = 64;
pub const max_effects = 16;

pub const Source = struct {
    file: []const u8,
    lba: u32,
    size: u32,
    sha256: []const u8,
};
pub const Location = struct {
    id: []const u8,
    kind: enum { world_region, field_room },
    source_file: ?[]const u8 = null,
    source_room: ?u8 = null,
    world_region: ?u8 = null,
};
pub const CoordinateDomain = coordinates.Domain;
pub const Coordinate = coordinates.Coordinate;
pub const Rectangle = coordinates.Rectangle;
pub const Direction = enum { down, up, left, right };
pub const Trigger = coordinates.Trigger(Direction);
pub const Origin = struct { location_id: []const u8, trigger: Trigger };
pub const Destination = coordinates.Destination;
pub const StoryValue = struct {
    id: []const u8,
    storage: enum { scenario },
    byte_index: u8,

    pub fn scenarioIndex(id: []const u8) ?u8 {
        const index = validation.parseScenarioId(id) orelse return null;
        return if (index < 240) @intCast(index) else null;
    }

    pub fn alreadyDefined(self: StoryValue, previous: []const StoryValue) bool {
        for (previous) |other| if (other.byte_index == self.byte_index) return true;
        return false;
    }
};
pub const TrackCommand = struct {
    kind: enum { move, finish },
    direction: ?Direction = null,
    cells: ?u16 = null,
};
pub const Track = struct {
    id: []const u8,
    selector: u8,
    commands: []const TrackCommand,
};
pub const Effect = struct {
    kind: enum {
        glyph_descriptor_display,
        queue_track,
        wait_text_queue_empty,
        descriptor_state_transition,
        open_dialogue_box,
        start_or_wait_dialogue,
        dialogue,
        wait_for_accept,
        close_dialogue_box,
        wait_event_flags_low2_clear,
        story_or,
        area_index_set,
    },
    source_offset: u32,
    source_address: u32,
    operands: []const u8,
    flag: ?event_runtime.Flag = null,
    area_index: ?u16 = null,
    area_index_source_address: ?u32 = null,
    track: ?Track = null,
    selector: ?u8 = null,
    parameter: ?u8 = null,
    mask: ?u8 = null,
    slot: ?u8 = null,
    layout: ?u8 = null,
    code: ?u8 = null,
    speaker_slot: ?u8 = null,
    table: ?u8 = null,
    index: ?u8 = null,
    pages: ?[]const []const u8 = null,
};
pub const Reconstruction = struct {
    required: bool,
    same_room: bool,
    construction_story: enum { not_applicable, current_after_prefix_effects },

    pub fn matches(self: Reconstruction, field: bool, same_room: bool) bool {
        return self.required == field and self.same_room == same_room and
            (self.construction_story == .current_after_prefix_effects) == field;
    }
};

pub const Continuation = struct {
    kind: enum { field_ready, world_ready, ordinary_source_selection },
    automatic_program_id: ?[]const u8 = null,

    pub fn matches(self: Continuation, reconstruction: Reconstruction) bool {
        return switch (self.kind) {
            .world_ready => !reconstruction.required,
            .field_ready => reconstruction.required and !reconstruction.same_room,
            .ordinary_source_selection => reconstruction.same_room,
        };
    }
};

pub const PredicateTerm = struct {
    offset: u32,
    opcode: u8,
    operands: []const u8 = &.{},
    kind: []const u8,
    byte_index: ?u16 = null,
    mask: ?u8 = null,
};

pub const Predicate = struct {
    offset: u32,
    size: u32,
    terms: []const PredicateTerm = &.{},
};

pub const Provenance = struct {
    file: []const u8,
    room: ?u8 = null,
    entity: ?u8 = null,
    entry_offset: ?u32 = null,
    predicate_offset: ?u32 = null,
    predicate: ?Predicate = null,
    stream_offset: ?u32 = null,
    prefix_hex: ?[]const u8 = null,
    transition_offset: ?u32 = null,
    transition_operands: ?[]const u8 = null,
    world_table: ?[]const u8 = null,
    point_index: ?u8 = null,
    record_stride: ?u8 = null,
    consumers: []const []const u8,
};
pub const Route = struct {
    id: []const u8,
    status: enum { proven },
    source_order: u8,
    origin: Origin,
    destination: Destination,
    conditions: []const event_runtime.Condition,
    event_flags_low2_clear: bool,
    effects: []const Effect,
    reconstruction: Reconstruction,
    continuation: Continuation,
    provenance: Provenance,
};
pub const CoordinateContracts = coordinates.Contracts;
pub const Coverage = struct {
    proven: u8,
    unresolved: u8,
    field_doorways: u8,
    world_entries_and_returns: u8,
    same_room_reconstructions: u8,
};
pub const Packet = struct {
    schema: []const u8,
    id: []const u8,
    content_sha256: []const u8,
    sources: []const Source,
    locations: []const Location,
    coordinate_contracts: CoordinateContracts,
    ordering: []const u8,
    story_values: []const StoryValue,
    routes: []const Route,
    coverage: Coverage,

    pub fn location(self: Packet, id: []const u8) ?Location {
        for (self.locations) |entry| if (std.mem.eql(u8, entry.id, id)) return entry;
        return null;
    }
    pub fn storyValue(self: Packet, id: []const u8) ?StoryValue {
        for (self.story_values) |entry| if (std.mem.eql(u8, entry.id, id)) return entry;
        return null;
    }
    pub fn route(self: Packet, id: []const u8) ?Route {
        for (self.routes) |entry| if (std.mem.eql(u8, entry.id, id)) return entry;
        return null;
    }
};

pub const FieldTrigger = Trigger.FieldInput;
pub const RequestTrigger = Trigger.Input;
pub const Request = struct {
    route_id: []const u8,
    origin_id: []const u8,
    trigger: RequestTrigger,
    event_flags_low2: u2 = 0,
};
pub const TransitionPlan = struct {
    route_id: []const u8,
    source_order: u8,
    destination: Destination,
    effects: []const Effect,
    reconstruction: Reconstruction,
    continuation: Continuation,
};

fn validId(id: []const u8) !void {
    if (!validation.isAsciiId(id, 96, "_")) return error.InvalidRouteId;
}

fn validHash(hash: []const u8) !void {
    if (!validation.isHex64(hash)) return error.InvalidRouteIdentity;
}

fn validCoordinate(value: Coordinate) !void {
    if (!value.inBounds(4096)) return error.InvalidRouteCoordinate;
}

fn validateCondition(packet: Packet, condition: event_runtime.Condition) !void {
    if (condition.flag.mask == 0 or packet.storyValue(condition.flag.id) == null) return error.UnsupportedRoutePredicate;
}

fn validateEffect(packet: Packet, effect: Effect) !void {
    if (effect.source_address != 0x80010000 + effect.source_offset or effect.operands.len > 8) return error.InvalidRouteEffect;
    switch (effect.kind) {
        .story_or => {
            const value = effect.flag orelse return error.InvalidRouteEffect;
            if (value.mask == 0 or packet.storyValue(value.id) == null) return error.UnknownRouteStoryValue;
            if (effect.operands.len != 2) return error.InvalidRouteEffect;
        },
        .area_index_set => {
            if (effect.operands.len != 1 or effect.area_index == null or effect.area_index_source_address == null) return error.InvalidRouteEffect;
            if (effect.area_index_source_address.? != 0x80171C2C + 2 * @as(u32, effect.operands[0])) return error.InvalidRouteEffect;
        },
        .queue_track => {
            const track = effect.track orelse return error.InvalidRouteEffect;
            try validId(track.id);
            if (track.commands.len == 0 or track.commands[track.commands.len - 1].kind != .finish) return error.InvalidRouteTrack;
            for (track.commands) |command| switch (command.kind) {
                .move => if (command.direction == null or command.cells == null or command.cells.? == 0) return error.InvalidRouteTrack,
                .finish => if (command.direction != null or command.cells != null) return error.InvalidRouteTrack,
            };
        },
        .descriptor_state_transition => if (effect.selector == null or effect.parameter == null or effect.mask == null or effect.mask.? == 0) return error.InvalidRouteEffect,
        .open_dialogue_box => if (effect.slot == null or effect.layout == null) return error.InvalidRouteEffect,
        .start_or_wait_dialogue => if (effect.slot == null or effect.code == null) return error.InvalidRouteEffect,
        .dialogue => if (effect.speaker_slot == null or effect.table == null or effect.index == null or effect.pages == null or effect.pages.?.len == 0) return error.InvalidRouteEffect,
        else => {},
    }
}

pub fn validate(packet: Packet) !void {
    if (!std.mem.eql(u8, packet.schema, schema)) return error.UnsupportedRouteSchema;
    try validId(packet.id);
    try validHash(packet.content_sha256);
    if (packet.sources.len == 0 or packet.sources.len > 8 or packet.locations.len == 0 or packet.locations.len > 16 or packet.routes.len == 0 or packet.routes.len > max_routes) return error.InvalidRouteContent;
    if (packet.coverage.proven != packet.routes.len or packet.coverage.unresolved != 0) return error.InvalidRouteCoverage;
    for (packet.sources) |source| {
        if (source.file.len == 0 or source.size == 0) return error.InvalidRouteSource;
        try validHash(source.sha256);
    }
    for (packet.locations, 0..) |location, index| {
        try validId(location.id);
        if (validation.containsId(Location, packet.locations[0..index], location.id)) return error.DuplicateRouteLocation;
        switch (location.kind) {
            .world_region => if (location.world_region == null or location.source_room != null or location.source_file != null) return error.InvalidRouteLocation,
            .field_room => {
                if (location.source_room == null or location.world_region != null) return error.InvalidRouteLocation;
                if (!std.mem.eql(u8, location.source_file orelse return error.InvalidRouteLocation, "DATA/02_AREA.B/VB6.BIN")) return error.InvalidRouteLocation;
            },
        }
    }
    for (packet.story_values, 0..) |value, index| {
        try validId(value.id);
        if (StoryValue.scenarioIndex(value.id) != value.byte_index) return error.InvalidRouteStoryValue;
        if (value.alreadyDefined(packet.story_values[0..index])) return error.DuplicateRouteStoryValue;
    }
    for (packet.routes, 0..) |route, index| {
        try validId(route.id);
        if (validation.containsId(Route, packet.routes[0..index], route.id)) return error.DuplicateRoute;
        const origin = packet.location(route.origin.location_id) orelse return error.UnknownRouteOrigin;
        const destination_location = packet.location(route.destination.location_id) orelse return error.UnknownRouteDestination;
        if (route.effects.len > max_effects) return error.TooManyRouteEffects;
        if (route.event_flags_low2_clear != (origin.kind == .field_room)) return error.InvalidRouteBarrier;
        const trigger = route.origin.trigger;
        switch (trigger.kind) {
            .field_rectangle => {
                if (origin.kind != .field_room or trigger.point != null) return error.InvalidRouteTrigger;
                const rect = trigger.rectangle orelse return error.InvalidRouteTrigger;
                if (rect.domain != .field_pixel or rect.w <= 0 or rect.h <= 0 or rect.w > 2040 or rect.h > 2040) return error.InvalidRouteTrigger;
                try validCoordinate(.{ .domain = rect.domain, .x = rect.x, .y = rect.y });
            },
            .world_point => {
                if (origin.kind != .world_region or trigger.rectangle != null or trigger.direction != null) return error.InvalidRouteTrigger;
                const point = trigger.point orelse return error.InvalidRouteTrigger;
                if (point.domain != .world_cell) return error.InvalidRouteTrigger;
                try validCoordinate(point);
            },
            .ordinary_event => if (origin.kind != .field_room or trigger.rectangle != null or trigger.point != null or trigger.direction != null) return error.InvalidRouteTrigger,
        }
        const destination = route.destination;
        if (!destination.hasDomains(destination_location.kind == .world_region)) return error.InvalidRouteCoordinateDomain;
        try validCoordinate(destination.spawn);
        try validCoordinate(destination.source_spawn);
        if (!destination.matchesSource()) return error.RouteCoordinateMismatch;
        for (route.conditions) |condition| try validateCondition(packet, condition);
        for (route.effects) |effect| try validateEffect(packet, effect);
        const same_room = origin.kind == .field_room and std.mem.eql(u8, route.origin.location_id, destination.location_id);
        if (!route.reconstruction.matches(destination_location.kind == .field_room, same_room)) return error.InvalidRouteReconstruction;
        if (route.continuation.automatic_program_id != null) return error.UnsupportedRouteContinuation;
        if (!route.continuation.matches(route.reconstruction)) return error.InvalidRouteContinuation;
        if (origin.kind == .field_room) {
            if (route.provenance.room == null or route.provenance.entity == null or route.provenance.entity.? != route.source_order or route.provenance.stream_offset == null) return error.InvalidRouteProvenance;
            if (!std.mem.eql(u8, route.provenance.file, "DATA/02_AREA.B/VB6.BIN")) return error.InvalidRouteProvenance;
        }
    }
}

pub const ParsedPacket = @import("zon_load").Parsed(Packet);

pub fn load(allocator: std.mem.Allocator, bytes: []const u8) !ParsedPacket {
    if (bytes.len > max_json_bytes) return error.RouteContentTooLarge;
    const parsed = try @import("zon_load").document.parse(Packet, allocator, bytes, .{ .allocate = .alloc_always });
    errdefer parsed.deinit();
    try validate(parsed.value);
    return parsed;
}

pub fn plan(packet: Packet, story: *const event_runtime.StoryState, request: Request) !TransitionPlan {
    try validate(packet);
    const route = packet.route(request.route_id) orelse return error.UnknownRoute;
    if (!std.mem.eql(u8, route.origin.location_id, request.origin_id)) return error.RouteOriginMismatch;
    if (!story.matches(route.conditions)) return error.RouteIneligible;
    if (route.event_flags_low2_clear and request.event_flags_low2 != 0) return error.TransitionBarrierBlocked;
    if (!route.origin.trigger.matches(request.trigger)) return error.RouteTriggerMismatch;
    return .{
        .route_id = route.id,
        .source_order = route.source_order,
        .destination = route.destination,
        .effects = route.effects,
        .reconstruction = route.reconstruction,
        .continuation = route.continuation,
    };
}
