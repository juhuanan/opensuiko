const std = @import("std");
const validation = @import("validation");
const motion = @import("field_motion");
const dialogue = @import("field_dialogue");
pub const zon = @import("audience_data").zon;
pub const Direction = motion.Direction;
pub const TrackCommand = motion.TrackCommand;
pub const Track = motion.Track;
pub const Text = dialogue.Text;
pub const TextState = dialogue.TextState;
pub const Command = struct {
    kind: enum { align_hero, actor_transition, open_box, speaker, text, wait_confirm, close_box, queue_track, wait_tracks, delay, cue, pan, next_variant, previous_variant, wait_variant, set_variant, actor_motion, actor_x, actor_y, release_actor, create_double, choice, jump, branch_choice, label, free_double, follow_character, complete_audience, wait_boxes, finish },
    actor: ?[]const u8 = null,
    character: ?[]const u8 = null,
    box: ?u8 = null,
    image: ?u8 = null,
    name: ?[]const u8 = null,
    text: ?[]const u8 = null,
    track: ?[]const u8 = null,
    transition: ?u2 = null,
    x: ?i32 = null,
    y: ?i32 = null,
    updates: ?u16 = null,
    cue: ?u16 = null,
    dx: ?i32 = null,
    dy: ?i32 = null,
    variant: ?u8 = null,
    value: ?u8 = null,
    options: ?u8 = null,
    target: ?u16 = null,
};
pub const Actor = struct { id: []const u8, graphic: []const u8, x: i32, y: i32, motion: u8, variant: u8, attached: bool, auto_animate: bool = false };
pub const Bounds = motion.Bounds;
pub const AnimationClip = motion.AnimationClip;
pub const Animation = motion.Animation;
pub const Content = struct {
    animations: []const Animation,
    default_text_pace: u8,
    nominal_updates_per_second: u16,
    actors: []const Actor,
    schema: []const u8,
    id: []const u8,
    commands: []const Command,
    tracks: []const Track,
    texts: []const Text,

    pub fn animation(self: Content, graphic: []const u8) ?Animation {
        for (self.animations) |entry| if (std.mem.eql(u8, entry.graphic, graphic)) return entry;
        return null;
    }
    pub fn track(self: Content, id: []const u8) ?Track {
        for (self.tracks) |entry| if (std.mem.eql(u8, entry.id, id)) return entry;
        return null;
    }
    pub fn text(self: Content, id: []const u8) ?Text {
        for (self.texts) |entry| if (std.mem.eql(u8, entry.id, id)) return entry;
        return null;
    }
    pub fn validate(self: Content) !void {
        if (!std.mem.eql(u8, self.schema, "suikoden-opening-audience/2")) return error.UnsupportedAudienceSchema;
        if (!std.mem.eql(u8, self.id, "palace_audience") or self.commands.len == 0 or self.commands.len > 512 or self.tracks.len > 64 or self.texts.len > 64) return error.InvalidAudience;
        if (self.nominal_updates_per_second != 60) return error.UnsupportedOpeningCadence;
        if (self.animations.len == 0 or self.animations.len > 32) return error.InvalidAudienceAnimation;
        for (self.animations, 0..) |entry, i| {
            try validId(entry.graphic);
            for (self.animations[0..i]) |other| if (std.mem.eql(u8, entry.graphic, other.graphic)) return error.InvalidAudienceAnimation;
            for (entry.clips) |clip| {
                if (clip.ticks.len == 0 or clip.ticks.len > 64) return error.InvalidAudienceAnimation;
                if (clip.bounds.len != clip.ticks.len) return error.InvalidAudienceAnimation;
                for (clip.ticks) |ticks| if (ticks == 0 or ticks > 256) return error.InvalidAudienceAnimation;
            }
        }
        if (self.animation("hero") == null) return error.InvalidAudienceAnimation;
        if (self.actors.len == 0 or self.actors.len > 64) return error.InvalidAudienceActors;
        for (self.actors, 0..) |actor, i| {
            try validId(actor.id);
            try validId(actor.graphic);
            if (self.animation(actor.graphic) == null) return error.InvalidAudienceAnimation;
            if (actor.x < 0 or actor.x > 2040 or actor.y < 0 or actor.y > 2040 or actor.variant > 3) return error.InvalidAudienceActor;
            for (self.actors[0..i]) |other| if (std.mem.eql(u8, actor.id, other.id)) return error.InvalidAudienceActors;
        }
        for (self.tracks, 0..) |entry, i| {
            try validId(entry.id);
            try validId(entry.actor);
            for (self.tracks[0..i]) |other| if (std.mem.eql(u8, other.id, entry.id)) return error.DuplicateAudienceTrack;
            try motion.validateTrack(entry);
            for (entry.commands) |command| if (command.kind == .hold or command.kind == .hop) return error.UnsupportedAudienceTrack;
        }
        for (self.texts, 0..) |entry, i| {
            try validId(entry.id);
            if (entry.tokens.len == 0 or entry.tokens.len > 4096) return error.InvalidAudienceText;
            for (self.texts[0..i]) |other| if (std.mem.eql(u8, other.id, entry.id)) return error.DuplicateAudienceText;
            for (entry.tokens) |token| {
                if ((token.kind == .glyph) != (token.text != null) or (token.kind == .pace or token.kind == .countdown) != (token.value != null)) return error.InvalidAudienceToken;
                if (token.text) |glyph| if (glyph.len > 4 or !std.unicode.utf8ValidateSlice(glyph)) return error.InvalidAudienceToken;
            }
        }
        for (self.commands, 0..) |command, i| {
            if (command.actor) |id| try validId(id);
            if (command.character) |id| try validId(id);
            if (command.updates) |updates| if (updates == 0 or updates > 4096) return error.InvalidAudienceDuration;
            if (command.name) |name| if (name.len > 64 or !std.unicode.utf8ValidateSlice(name)) return error.InvalidAudienceName;
            if (command.box) |box| if (box > 1) return error.InvalidAudienceBox;
            if (command.text) |id| if (self.text(id) == null) return error.UnknownAudienceText;
            if (command.track) |id| if (self.track(id) == null) return error.UnknownAudienceTrack;
            if (command.target) |target| if (target >= self.commands.len) return error.InvalidAudienceBranch;
            if ((command.kind == .finish) != (i == self.commands.len - 1)) return error.InvalidAudienceEnd;
            const valid = switch (command.kind) {
                .align_hero => command.x != null and command.y != null,
                .actor_transition => command.actor != null and command.transition != null,
                .open_box => command.box != null and command.actor != null,
                .speaker => command.box != null and command.image != null and command.name != null,
                .text => command.box != null and command.text != null,
                .close_box => command.box != null,
                .queue_track => command.track != null,
                .delay => command.updates != null,
                .cue => command.cue != null,
                .pan => command.dx != null and command.dy != null and command.updates != null,
                .next_variant, .previous_variant, .wait_variant, .release_actor => command.actor != null,
                .set_variant => command.actor != null and command.variant != null,
                .actor_motion, .actor_x, .actor_y => command.actor != null and command.value != null,
                .create_double => command.actor != null and command.character != null and command.x != null and command.y != null,
                .choice => command.box != null and command.options == 2,
                .jump, .branch_choice => command.target != null,
                .follow_character => command.character != null,
                else => true,
            };
            if (!valid) return error.InvalidAudienceCommand;
        }
    }
};
fn validId(id: []const u8) !void {
    if (!validation.isAsciiId(id, 64, "_")) return error.InvalidAudienceId;
}
pub const ParsedContent = @import("zon_load").Parsed(Content);

pub fn load(allocator: std.mem.Allocator, bytes: []const u8) !ParsedContent {
    if (bytes.len > 512 * 1024) return error.AudienceTooLarge;
    const parsed = try @import("zon_load").parseWire(Content, allocator, bytes, .{});
    errdefer parsed.deinit();
    try parsed.value.validate();
    return parsed;
}

pub const Effect = motion.Effect;
pub const hop_offsets = motion.hop_offsets;
pub const ActorMotion = motion.ActorMotion;
pub const SpriteAnimation = motion.SpriteAnimation;
pub const Alignment = motion.Alignment;
pub const Pan = motion.Pan;
pub const TrackState = motion.TrackState;
pub const Support = motion.Support;
pub const Pose = motion.Pose;
pub const FieldContext = motion.FieldContext;
pub const Avatar = motion.Avatar;
pub const Box = dialogue.Box;
pub const Follower = struct {
    actor: Avatar,
    previous_hero: Point,

    pub fn start(content: Content, hero: ActorMotion) !Follower {
        const clip = (content.animation("palace_character_110") orelse return error.UnknownAudienceGraphic).clips[0];
        return .{ .actor = .{ .id = "teo_follower", .graphic = "palace_character_110", .motion = .{ .x = hero.x, .y = @mod(hero.y - 16, 2048), .speed = 2 }, .variant = 0, .attached = true, .sprite = SpriteAnimation.start(clip) }, .previous_hero = .{ .x = hero.x, .y = hero.y - 8 } };
    }
    pub fn beforeHeroStep(self: *Follower, content: Content, hero: ActorMotion) !void {
        const actor_motion = &self.actor.motion;
        const direction: Direction = if (actor_motion.y < hero.y) .down else if (actor_motion.y > hero.y) .up else if (actor_motion.x < hero.x) .right else if (actor_motion.x > hero.x) .left else return;
        try self.actor.face(content, direction);
        actor_motion.x = @mod(self.previous_hero.x, 2048);
        actor_motion.y = @mod(self.previous_hero.y, 2048);
        actor_motion.offset_x = switch (direction) {
            .left => 8,
            .right => -8,
            else => 0,
        };
        actor_motion.offset_y = switch (direction) {
            .up => 8,
            .down => -8,
            else => 0,
        };
        self.previous_hero = .{ .x = hero.x, .y = hero.y };
    }
};
pub const Point = motion.Point;
pub const Selection = struct {
    row: u8 = 0,
    y: i32 = 156,
    from_y: i32 = 156,
    remaining: u8 = 8,
    moving: bool = true,
    outline_only: bool = true,

    pub fn select(self: *Selection, row: u8) void {
        self.row = row;
        self.from_y = self.y;
        self.remaining = 8;
        self.moving = true;
    }
    pub fn tick(self: *Selection) void {
        self.outline_only = self.moving;
        if (!self.moving) return;
        const target: i32 = 156 + @as(i32, self.row) * 12;
        // The source divides coordinates relative to the viewport centre.
        self.y = @divTrunc((self.from_y - 120) * @as(i32, self.remaining) + (target - 120) * (8 - @as(i32, self.remaining)), 8) + 120;
        if (self.remaining == 0) self.moving = false else self.remaining -= 1;
    }
};
pub const Stage = struct { hero: Point, camera: Point, width: i32, height: i32, player_name: []const u8 };
pub const Input = struct { confirm: bool = false, up: bool = false, down: bool = false };
pub const Emission = struct { cue: ?u16 = null, completed: bool = false };
const Job = struct { track: []const u8, actor: u8, state: TrackState };
pub const State = struct {
    cursor: u16 = 0,
    active: bool = true,
    elapsed: u32 = 0,
    actors: [66]Avatar = @splat(Avatar.empty),
    actor_count: u8,
    hero: u8,
    double: u8,
    jobs: [30]?Job = @splat(null),
    alignment: ?Alignment = null,
    delay: u16 = 0,
    pan: ?Pan = null,
    camera: Point,
    width: i32,
    height: i32,
    player_name: []const u8,
    boxes: [2]Box = @splat(.{}),
    text_box: ?u1 = null,
    choice_open: bool = false,
    choice: u1 = 0,
    selection: ?Selection = null,
    following_teo: bool = false,
    follower: ?Follower = null,
    audience_complete: bool = false,
    cue: u16 = 129,
    cached_cue: ?u16 = null,
    allow_player_animation: bool = true,

    pub fn playerName(self: *const State) []const u8 {
        return self.player_name;
    }

    pub fn start(content: Content, stage: Stage) !State {
        try content.validate();
        if (stage.width < 320 or stage.height < 240 or stage.width > 2048 or stage.height > 2048 or stage.player_name.len == 0 or stage.player_name.len > 32) return error.InvalidAudienceStage;
        const hero_index: u8 = @intCast(content.actors.len);
        var result: State = .{ .actor_count = hero_index + 2, .hero = hero_index, .double = hero_index + 1, .camera = stage.camera, .width = stage.width, .height = stage.height, .player_name = stage.player_name };
        for (content.actors, 0..) |actor, i| result.actors[i] = .{ .id = actor.id, .graphic = actor.graphic, .motion = .{ .x = actor.x, .y = actor.y, .speed = actor.motion }, .variant = actor.variant, .attached = actor.attached, .auto_animate = actor.auto_animate, .sprite = SpriteAnimation.start(content.animation(actor.graphic).?.clips[actor.variant]) };
        result.actors[hero_index] = .{ .id = "hero", .graphic = "hero", .motion = .{ .x = stage.hero.x, .y = stage.hero.y, .speed = 0 }, .variant = 0, .attached = true, .sprite = SpriteAnimation.start(content.animation("hero").?.clips[0]) };
        result.actors[result.double] = result.actors[hero_index];
        result.actors[result.double].id = "audience_double";
        result.actors[result.double].attached = false;
        return result;
    }
    pub fn avatar(self: *State, id: []const u8) !*Avatar {
        for (self.actors[0..self.actor_count]) |*actor| if (std.mem.eql(u8, actor.id, id)) return actor;
        return error.UnknownAudienceActor;
    }
    fn actorIndex(self: State, id: []const u8) !u8 {
        for (self.actors[0..self.actor_count], 0..) |actor, i| if (std.mem.eql(u8, actor.id, id)) return @intCast(i);
        return error.UnknownAudienceActor;
    }
    pub fn tracksBusy(self: State) bool {
        for (self.jobs) |job| if (job != null) return true;
        return false;
    }
    pub fn fieldPass(self: *State, content: Content) void {
        const context: FieldContext = .{ .camera = self.camera, .allow_player_animation = self.allow_player_animation, .hero_speed = self.actors[self.hero].motion.speed };
        self.actors[self.hero].fieldTick(content, true, context);
        if (self.follower) |*follower| follower.actor.fieldTick(content, true, context);
        for (self.actors[0..self.actor_count], 0..) |*actor, i| if (i != self.hero) actor.fieldTick(content, false, context);
    }
    fn stepActor(self: *State, content: Content, index: u8, direction: Direction) !void {
        if (index == self.hero) if (self.follower) |*follower| try follower.beforeHeroStep(content, self.actors[index].motion);
        self.actors[index].motion.step(direction);
    }
    pub fn textBusy(self: State) bool {
        return if (self.text_box) |box| !self.boxes[box].text.done else false;
    }
    fn cameraFromHero(self: *State) void {
        const actor = self.actors[self.hero].motion;
        self.camera = .{ .x = std.math.clamp(actor.x + actor.offset_x - 152, 0, self.width - 320), .y = std.math.clamp(actor.y + actor.offset_y - 112, 0, self.height - 240) };
    }
    fn command(self: *State, content: Content, input: Input, output: *Emission) !void {
        self.allow_player_animation = false;
        const entry = content.commands[self.cursor];
        switch (entry.kind) {
            .align_hero => {
                self.alignment = try Alignment.start(self.actors[self.hero].motion.x, self.actors[self.hero].motion.y, entry.x.?, entry.y.?);
                self.allow_player_animation = true;
            },
            .actor_transition => {
                const actor = try self.avatar(entry.actor.?);
                const transition = entry.transition.?;
                actor.orientation_flags = switch (transition) {
                    0 => actor.orientation_flags & 2,
                    1 => actor.orientation_flags | 1,
                    2 => actor.orientation_flags & 1,
                    3 => actor.orientation_flags | 2,
                };
                if (actor.variant != transition) try actor.setVariant(content, transition);
            },
            .open_box => {
                const box = &self.boxes[entry.box.?];
                if (box.phase != .closed) return;
                const actor = self.actors[try self.actorIndex(entry.actor.?)];
                box.* = .{ .phase = .opening, .transition = 20, .actor = entry.actor.?, .origin = .{ .x = actor.motion.x + 8 - self.camera.x, .y = actor.motion.y - 24 - self.camera.y } };
                output.cue = 0x501;
            },
            .speaker => {
                const box = &self.boxes[entry.box.?];
                if (!box.prefix_started) {
                    box.prefix_started = true;
                    box.name = entry.name.?;
                    box.image = entry.image.?;
                    return;
                }
                if (!box.prefix_done) return;
            },
            .text => self.boxes[entry.box.?].pending_text = entry.text.?,
            .wait_confirm => if (!input.confirm) return,
            .close_box => {
                const box = &self.boxes[entry.box.?];
                box.phase = .closing;
                box.transition = 20;
            },
            .queue_track => {
                const track_data = content.track(entry.track.?).?;
                const index = try self.actorIndex(track_data.actor);
                const actor = &self.actors[index];
                if (!actor.attached) return error.UnattachedAudienceActor;
                var count: usize = 0;
                for (self.jobs) |job| count += @intFromBool(job != null);
                if (count == self.jobs.len) return error.AudienceQueueFull;
                if (self.jobs[count] != null) return error.UnsupportedAudienceQueueOverlap;
                self.jobs[count] = .{ .track = track_data.id, .actor = index, .state = try TrackState.start(track_data, actor.motion.speed) };
                actor.motion.speed = 2;
                actor.motion.offset_x = 0;
                actor.motion.offset_y = 0;
            },
            .wait_tracks => if (self.tracksBusy()) return,
            .delay => self.delay = entry.updates.?,
            .pan => self.pan = .{ .dx = entry.dx.?, .dy = entry.dy.?, .remaining = entry.updates.? },
            .cue => {
                const cue = entry.cue.?;
                if (self.cached_cue != cue) output.cue = cue;
                self.cue = cue;
                if (cue >= 0x201 and cue <= 0x445) self.cached_cue = cue;
            },
            .next_variant, .previous_variant, .set_variant, .wait_variant => {
                const actor = try self.avatar(entry.actor.?);
                if (entry.kind == .wait_variant and actor.sprite.active) return;
                const variant = switch (entry.kind) {
                    .next_variant => actor.variant +% 1,
                    .previous_variant => actor.variant -% 1,
                    .set_variant => entry.variant.?,
                    else => actor.variant,
                };
                try actor.setVariant(content, variant);
            },
            .actor_motion => (try self.avatar(entry.actor.?)).motion.speed = entry.value.?,
            .actor_x => (try self.avatar(entry.actor.?)).motion.x = @as(i32, entry.value.?) * 8,
            .actor_y => (try self.avatar(entry.actor.?)).motion.y = @as(i32, entry.value.?) * 8,
            .release_actor => {
                const actor = try self.avatar(entry.actor.?);
                actor.motion.speed = 0;
                actor.released = true;
                actor.variant = 254;
            },
            .create_double => {
                if (!std.mem.eql(u8, entry.character.?, "hero")) return error.UnsupportedAudienceDouble;
                const actor = &self.actors[self.double];
                actor.attached = true;
                actor.released = false;
                actor.motion = .{ .x = entry.x.?, .y = entry.y.?, .speed = 0 };
                try actor.setVariant(content, 0);
            },
            .choice => {
                if (!self.choice_open) {
                    self.choice_open = true;
                    self.choice = 0;
                    self.selection = .{};
                    return;
                }
                if (input.confirm and !input.up and !input.down) {
                    self.choice_open = false;
                    self.selection = null;
                } else {
                    if (!input.confirm and input.up != input.down) {
                        self.choice ^= 1;
                        self.selection.?.select(self.choice);
                    }
                    return;
                }
            },
            .jump => {
                self.cursor = entry.target.?;
                return;
            },
            .branch_choice => if (self.choice != 0) {
                self.cursor = entry.target.?;
                return;
            },
            .label => {},
            .free_double => self.actors[self.double].attached = false,
            .follow_character => {
                if (!std.mem.eql(u8, entry.character.?, "teo")) return error.UnsupportedAudienceFollower;
                self.following_teo = true;
                self.follower = try Follower.start(content, self.actors[self.hero].motion);
            },
            .complete_audience => self.audience_complete = true,
            .wait_boxes, .finish => {
                for (self.boxes) |box| if (box.changing()) return;
                if (entry.kind == .finish) {
                    self.active = false;
                    self.allow_player_animation = true;
                    output.completed = true;
                }
            },
        }
        self.cursor += 1;
    }
    pub fn tick(self: *State, content: Content, input: Input) !Emission {
        var output: Emission = .{};
        if (!self.active) return output;
        if (self.cursor >= content.commands.len) return error.InvalidAudienceCursor;
        const blocked = self.delay != 0 or self.pan != null or (self.alignment != null and self.alignment.?.active()) or self.textBusy();
        if (!blocked) try self.command(content, input, &output);
        for (&self.boxes) |*box| {
            box.tickTransition();
            if (box.phase != .open) continue;
            if (box.prefix_started and !box.prefix_done) {
                box.prefix_visible += 1;
                box.prefix_done = box.prefix_visible > box.name.len;
            }
            if (box.text.id) |id| try box.text.tick(content.text(id).?, self.player_name);
        }
        if (self.selection) |*selection| selection.tick();
        if (self.alignment) |*alignment| {
            if (alignment.tick()) |direction| {
                const actor = &self.actors[self.hero];
                actor.motion.speed = 2;
                try actor.face(content, direction);
                try self.stepActor(content, self.hero, direction);
            }
            self.cameraFromHero();
            if (!alignment.active()) self.alignment = null;
        }
        if (self.delay != 0) self.delay -= 1;
        if (self.pan) |*pan| if (pan.tick(&self.camera)) {
            self.pan = null;
        };
        var hero_queued = false;
        for (&self.jobs) |*job| if (job.*) |*current| {
            const actor = &self.actors[current.actor];
            const track_data = content.track(current.track).?;
            const was_moving = actor.motion.moving();
            const previous_motion = current.state.motion;
            if (current.actor == self.hero) hero_queued = true;
            if (try current.state.tick(track_data, was_moving)) |effect| {
                if (effect.kind == .vertical_offset) {
                    actor.motion.offset_y = effect.offset_y;
                } else {
                    if (effect.kind != .advance) try actor.face(content, effect.direction);
                    if (effect.kind != .face) try self.stepActor(content, current.actor, effect.direction);
                }
            }
            actor.motion.speed = current.state.motion;
            if (!current.state.active) {
                job.* = null;
            } else if (was_moving and actor.attached and !actor.released) {
                const ticks: u8 = (if (current.actor == self.hero) previous_motion else @as(u8, 0)) + @as(u8, @intFromBool(actor.auto_animate));
                for (0..ticks) |_| actor.sprite.tick(content.animation(actor.graphic).?.clips[actor.variant]);
            }
        };
        if (hero_queued) self.cameraFromHero();
        if (self.text_box) |box| if (input.confirm) self.boxes[box].text.acknowledge();
        for (&self.boxes, 0..) |*box, i| if (box.pending_text) |id| {
            box.text = TextState.start(content.text(id).?, content.default_text_pace);
            box.pending_text = null;
            self.text_box = @intCast(i);
        };
        // The field actor pass follows the event, widget, upload and queue consumers.
        self.fieldPass(content);
        self.elapsed += 1;
        return output;
    }
};
