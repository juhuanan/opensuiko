const std = @import("std");
const runtime = @import("event_runtime");
const allocator = std.testing.allocator;

pub fn load(comptime T: type, path: []const u8) !if (T == runtime.Content) runtime.Content.ParsedContent else std.json.Parsed(T) {
    const bytes = try std.Io.Dir.cwd().readFileAlloc(std.testing.io, path, allocator, .limited(1024 * 1024));
    defer allocator.free(bytes);
    if (T == runtime.Content) return runtime.Content.loadWire(allocator, bytes, .{});
    return std.json.parseFromSlice(T, allocator, bytes, .{ .allocate = .alloc_always });
}

pub fn roundTrip(comptime T: type, value: T) !std.json.Parsed(T) {
    const bytes = try std.json.Stringify.valueAlloc(allocator, value, .{});
    defer allocator.free(bytes);
    return std.json.parseFromSlice(T, allocator, bytes, .{ .allocate = .alloc_always });
}

pub const CoreSnapshot = struct { instance: runtime.Instance, story: runtime.StoryState };

pub const Host = struct {
    instance: runtime.Instance,
    applied: ?u64 = null,
    party: [6]u8,
    active_party_count: u8 = 6,
    descriptor_flags: [2]u8 = .{ 0xFF, 0 },
    story_effect_applications: u8 = 0,
    effect_count: u8 = 0,
    effects: [64]u16 = @splat(0),

    pub fn apply(self: *Host, batch: runtime.EventBatch) !void {
        if (self.applied == batch.id) return error.DuplicateHostBatch;
        for (batch.slice()) |effect| {
            if (self.effect_count == self.effects.len) return error.TooManyHostEffects;
            self.effects[self.effect_count] = effect.origin;
            self.effect_count += 1;
            switch (effect.kind) {
                .request_area_party_prefix => {
                    if (self.active_party_count > self.party.len) return error.InvalidFixturePartyCount;
                    var saved = self.party;
                    self.party = @splat(0xFF);
                    var output: usize = 0;
                    for (effect.requested_prefix.?) |id| {
                        self.party[output] = id;
                        output += 1;
                        for (&saved) |*old| if (old.* == id) {
                            old.* = 0xFF;
                        };
                    }
                    for (saved) |id| if (id != 0xFF and output < self.active_party_count) {
                        self.party[output] = id;
                        output += 1;
                    };
                },
                .descriptor_flags => {
                    const index = effect.selector.? - 0x40;
                    if (index > 1) return error.UnsupportedFixtureDescriptor;
                    if (effect.parameter.? == 2)
                        self.descriptor_flags[index] &= effect.mask.?
                    else if (effect.parameter.? == 3)
                        self.descriptor_flags[index] |= effect.mask.?
                    else
                        return error.UnsupportedFixtureDescriptor;
                },
                .story_or => self.story_effect_applications += 1,
                else => {},
            }
        }
        self.applied = batch.id;
    }

    pub fn acknowledge(self: *Host, content: runtime.Content, story: *runtime.StoryState, batch_id: u64) !void {
        if (self.applied != batch_id) return error.MissingAppliedBatchReceipt;
        try runtime.acknowledge(content, &self.instance, story, batch_id);
    }

    pub fn pump(self: *Host, content: runtime.Content, story: *runtime.StoryState, input: runtime.Input) !runtime.StepResult {
        const result = try runtime.step(content, &self.instance, story, input);
        if (result.batch) |batch| {
            try self.apply(batch);
            try self.acknowledge(content, story, batch.id);
        }
        return result;
    }

    pub fn snapshot(self: Host, story: runtime.StoryState) HostSnapshot {
        return .{
            .instance = self.instance,
            .story = story,
            .applied = self.applied,
            .party = self.party,
            .active_party_count = self.active_party_count,
            .descriptor_flags = self.descriptor_flags,
            .story_effect_applications = self.story_effect_applications,
            .effect_count = self.effect_count,
            .effects = self.effects,
        };
    }
};

pub const HostSnapshot = struct {
    instance: runtime.Instance,
    story: runtime.StoryState,
    applied: ?u64,
    party: [6]u8,
    active_party_count: u8,
    descriptor_flags: [2]u8,
    story_effect_applications: u8,
    effect_count: u8,
    effects: [64]u16,
};

pub fn completions(content: runtime.Content, include_dialogue_flags: bool) [128][]const u8 {
    var result: [128][]const u8 = undefined;
    var count: usize = 0;
    for ([_][]const u8{ "alignment", "delay", "pan", "tracks", "text_queue", "box_0", "box_1" }) |id| {
        result[count] = id;
        count += 1;
    }
    if (include_dialogue_flags) {
        result[count] = "dialogue_flags";
        count += 1;
    }
    for (content.actors) |actor| {
        result[count] = actor.id;
        count += 1;
    }
    for (content.texts) |text| {
        result[count] = text.id;
        count += 1;
    }
    return result;
}

pub fn reviewContent(programs: []const runtime.Program) runtime.Content {
    return .{
        .schema = runtime.schema,
        .id = "review",
        .content_sha256 = "1111111111111111111111111111111111111111111111111111111111111111",
        .programs = programs,
    };
}
