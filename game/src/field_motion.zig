//! Shared field actor motion, sprite clocks and event track playback.
const std = @import("std");
pub const Direction = enum {
    up,
    right,
    down,
    left,
    fn opposite(self: Direction) Direction {
        return switch (self) {
            .up => .down,
            .down => .up,
            .left => .right,
            .right => .left,
        };
    }
};
pub const TrackCommand = struct {
    kind: enum { move, advance, set_motion, finish, hold, hop },
    direction: ?Direction = null,
    cells: ?u8 = null,
    motion: ?u8 = null,
    updates: ?u16 = null,

    pub fn jsonStringify(self: TrackCommand, writer: anytype) !void {
        try writer.beginObject();
        inline for (@typeInfo(TrackCommand).@"struct".field_names) |name| {
            const include = if (comptime std.mem.eql(u8, name, "updates")) self.updates != null else true;
            if (include) {
                try writer.objectField(name);
                try writer.write(@field(self, name));
            }
        }
        try writer.endObject();
    }
};
pub const Track = struct { id: []const u8, actor: []const u8, commands: []const TrackCommand };
pub const Bounds = struct { width: u8, height: u8 };
pub const AnimationClip = struct { flags: u8, ticks: []const u16, bounds: []const Bounds = &.{} };
pub const Animation = struct { graphic: []const u8, clips: [4]AnimationClip };
pub fn validateTrack(entry: Track) !void {
    if (entry.commands.len == 0 or entry.commands.len > 64) return error.InvalidAudienceTrack;
    var has_direction = false;
    for (entry.commands, 0..) |command, i| {
        if ((command.kind == .finish) != (i == entry.commands.len - 1)) return error.InvalidAudienceTrack;
        if ((command.kind == .move) != (command.direction != null) or (command.kind == .move or command.kind == .advance) != (command.cells != null) or (command.kind == .set_motion) != (command.motion != null)) return error.InvalidAudienceTrack;
        if (command.kind == .move) has_direction = true;
        if (command.kind == .advance and (!has_direction or command.cells.? == 0)) return error.InvalidAudienceTrack;
        if (command.motion == 255) return error.UnsupportedAudienceMotion;
        if ((command.kind == .hold) != (command.updates != null)) return error.InvalidAudienceTrack;
        if (command.updates) |updates| if (updates == 0 or updates > 1275 or updates % 5 != 0) return error.InvalidAudienceTrack;
    }
}
pub const Effect = struct { kind: enum { move, advance, face, vertical_offset }, actor: []const u8, direction: Direction, offset_y: i16 = 0 };
pub const hop_offsets = [_]i16{ -2, -4, -6, -8, -6, -4, -2, 0 };
pub const ActorMotion = struct {
    x: i32,
    y: i32,
    offset_x: i16 = 0,
    offset_y: i16 = 0,
    speed: u8,

    pub fn moving(self: ActorMotion) bool {
        return self.offset_x != 0 or self.offset_y != 0;
    }
    pub fn step(self: *ActorMotion, direction: Direction) void {
        const dx: i16 = switch (direction) {
            .left => -8,
            .right => 8,
            else => 0,
        };
        const dy: i16 = switch (direction) {
            .up => -8,
            .down => 8,
            else => 0,
        };
        self.x = @mod(self.x + dx, 2048);
        self.y = @mod(self.y + dy, 2048);
        self.offset_x = -dx;
        self.offset_y = -dy;
    }
    pub fn tick(self: *ActorMotion) void {
        self.offset_x = settle(self.offset_x, self.speed);
        self.offset_y = settle(self.offset_y, self.speed);
    }
    fn settle(offset: i16, speed: u8) i16 {
        return if (offset > 0) @max(0, offset - speed) else @min(0, offset + speed);
    }
};
pub const SpriteAnimation = struct {
    frame: u8 = 0,
    remaining: u16,
    active: bool,
    repeating: bool,

    pub fn start(clip: AnimationClip) SpriteAnimation {
        return .{ .remaining = clip.ticks[0], .active = clip.flags & 1 != 0, .repeating = clip.flags & 2 != 0 };
    }
    pub fn tick(self: *SpriteAnimation, clip: AnimationClip) void {
        if (!self.active) return;
        self.remaining -= 1;
        if (self.remaining != 0) return;
        if (self.frame + 1 < clip.ticks.len) {
            self.frame += 1;
        } else if (self.repeating) {
            self.frame = 0;
        } else self.active = false;
        self.remaining = clip.ticks[self.frame];
    }
};
pub const Alignment = struct {
    elapsed: u16 = 0,
    horizontal: u8,
    vertical: u8,
    horizontal_direction: Direction,
    vertical_direction: Direction,

    pub fn start(x: i32, y: i32, target_x: i32, target_y: i32) !Alignment {
        if (x < 0 or y < 0 or target_x < 0 or target_y < 0 or x > 2040 or y > 2040 or target_x > 2040 or target_y > 2040 or @mod(x, 8) != 0 or @mod(y, 8) != 0 or @mod(target_x, 8) != 0 or @mod(target_y, 8) != 0) return error.InvalidAudienceAlignment;
        return .{ .horizontal = @intCast(@divTrunc(@abs(target_x - x), 8)), .vertical = @intCast(@divTrunc(@abs(target_y - y), 8)), .horizontal_direction = if (x < target_x) .right else .left, .vertical_direction = if (y < target_y) .down else .up };
    }
    pub fn active(self: Alignment) bool {
        return self.elapsed < (@as(u16, self.horizontal) + self.vertical + 2) * 4;
    }
    pub fn tick(self: *Alignment) ?Direction {
        if (!self.active()) return null;
        const tick_index = self.elapsed;
        self.elapsed += 1;
        if (tick_index % 4 != 0) return null;
        const stage = tick_index / 4;
        if (stage < self.horizontal) return self.horizontal_direction;
        if (stage > self.horizontal and stage <= @as(u16, self.horizontal) + self.vertical) return self.vertical_direction;
        return null;
    }
};

pub const Pan = struct {
    dx: i32,
    dy: i32,
    remaining: u16,

    pub fn end(self: Pan, start: Point) !Point {
        return .{
            .x = std.math.cast(i32, @as(i64, start.x) + @as(i64, self.dx) * self.remaining) orelse return error.InvalidCameraPan,
            .y = std.math.cast(i32, @as(i64, start.y) + @as(i64, self.dy) * self.remaining) orelse return error.InvalidCameraPan,
        };
    }

    pub fn tick(self: *Pan, camera: *Point) bool {
        camera.x += self.dx;
        camera.y += self.dy;
        self.remaining -= 1;
        return self.remaining == 0;
    }
};
pub const TrackState = struct {
    cursor: u8 = 0,
    remaining: u8 = 0,
    hold_remaining: u16 = 0,
    hop_remaining: u8 = 0,
    direction: Direction = .down,
    advancing: bool = false,
    active: bool = true,
    motion: u8 = 2,
    saved_motion: u8,

    pub fn jsonStringify(self: TrackState, writer: anytype) !void {
        try writer.beginObject();
        inline for (@typeInfo(TrackState).@"struct".field_names) |name| {
            const include = if (comptime std.mem.eql(u8, name, "hold_remaining")) self.hold_remaining != 0 else if (comptime std.mem.eql(u8, name, "hop_remaining")) self.hop_remaining != 0 else true;
            if (include) {
                try writer.objectField(name);
                try writer.write(@field(self, name));
            }
        }
        try writer.endObject();
    }

    pub fn start(track_data: Track, motion: u8) !TrackState {
        try validateTrack(track_data);
        return .{ .saved_motion = motion };
    }
    // One queue-consumer update. The actor system owns movement completion.
    pub fn tick(self: *TrackState, track_data: Track, moving: bool) !?Effect {
        try validateTrack(track_data);
        if (self.cursor > track_data.commands.len or (self.active and self.cursor == track_data.commands.len)) return error.InvalidAudienceTrackCursor;
        if (!self.active) return null;
        if (self.hop_remaining != 0) {
            std.debug.assert(self.hop_remaining < hop_offsets.len and self.remaining == 0 and self.hold_remaining == 0 and self.motion == 0);
            self.hop_remaining -= 1;
            if (self.hop_remaining == 0) self.motion = self.saved_motion;
            return .{ .kind = .vertical_offset, .actor = track_data.actor, .direction = self.direction, .offset_y = hop_offsets[hop_offsets.len - 1 - self.hop_remaining] };
        }
        if (moving) return null;
        if (self.hold_remaining != 0) {
            std.debug.assert(self.remaining == 0 and self.motion == 0);
            self.hold_remaining -= 1;
            if (self.hold_remaining == 0) self.motion = self.saved_motion;
            return null;
        }
        if (self.remaining != 0) {
            self.remaining -= 1;
            return .{ .kind = if (self.advancing) .advance else .move, .actor = track_data.actor, .direction = if (self.advancing) self.direction.opposite() else self.direction };
        }
        const command = track_data.commands[self.cursor];
        self.cursor += 1;
        switch (command.kind) {
            .hop => {
                self.motion = 0;
                self.advancing = false;
                self.hop_remaining = hop_offsets.len - 1;
                return .{ .kind = .vertical_offset, .actor = track_data.actor, .direction = self.direction, .offset_y = hop_offsets[0] };
            },
            .hold => {
                self.motion = 0;
                self.advancing = false;
                self.hold_remaining = command.updates.?;
            },
            .set_motion => self.motion = command.motion.?,
            .finish => {
                self.active = false;
                self.motion = self.saved_motion;
            },
            .move, .advance => {
                self.advancing = command.kind == .advance;
                if (command.direction) |direction| self.direction = direction;
                const count = command.cells.?;
                if (count != 0) self.remaining = count - 1;
                return .{ .kind = if (count == 0) .face else if (self.advancing) .advance else .move, .actor = track_data.actor, .direction = if (self.advancing) self.direction.opposite() else self.direction };
            },
        }
        return null;
    }
};

pub const Support = struct { id: []const u8, height: u8, depth: i32 };
pub const Pose = struct { x: i32, y: i32, variant: u8, frame: u8, visible: bool = true };
pub const FieldContext = struct { camera: Point, allow_player_animation: bool, hero_speed: u8 };
pub const Avatar = struct {
    pub const empty: Avatar = .{ .id = "", .graphic = "", .motion = .{ .x = 0, .y = 0, .speed = 0 }, .variant = 0, .sprite = .{ .remaining = 0, .active = false, .repeating = false }, .attached = false };
    id: []const u8,
    graphic: []const u8,
    motion: ActorMotion,
    variant: u8,
    orientation_flags: u2 = 0,
    sprite: SpriteAnimation,
    attached: bool,
    released: bool = false,
    auto_animate: bool = false,
    pose: ?Pose = null,
    support: ?Support = null,

    pub fn drawPose(self: Avatar) Pose {
        return self.pose orelse .{ .x = self.motion.x + self.motion.offset_x, .y = self.motion.y + self.motion.offset_y, .variant = self.variant, .frame = self.sprite.frame };
    }
    // Ground-plane field passes: players interpolate before emission, NPCs after it.
    pub fn fieldTick(self: *Avatar, content: anytype, player: bool, context: FieldContext) void {
        self.fieldTickAnimation(content.animation(self.graphic), player, context);
    }
    pub fn fieldTickAnimation(self: *Avatar, animation: ?Animation, player: bool, context: FieldContext) void {
        _ = self.fieldTickAnimationCount(animation, player, context);
    }
    /// Report the primary clock invocations so a retained auxiliary owner can
    /// follow the same source work without owning a second primary clock.
    pub fn fieldTickAnimationCount(self: *Avatar, animation: ?Animation, player: bool, context: FieldContext) u8 {
        var tick_count: u8 = 0;
        if (player) self.motion.tick();
        if (self.attached and !self.released) {
            const clip = animation.?.clips[self.variant];
            const bounds = clip.bounds[self.sprite.frame];
            const x = self.motion.x + self.motion.offset_x;
            const y = self.motion.y + self.motion.offset_y;
            const visible = player or (x - context.camera.x + 24 >= 1 and x - context.camera.x - bounds.width < 320 and y - context.camera.y + bounds.height >= 1 and y - context.camera.y - bounds.height < 240);
            self.pose = .{ .x = x, .y = y, .variant = self.variant, .frame = self.sprite.frame, .visible = visible };
            const ticks: u8 = if (!self.motion.moving())
                @intFromBool((!player and self.auto_animate) or (self.sprite.frame != 1 and self.sprite.frame != 3))
            else if (player)
                (if (context.allow_player_animation) context.hero_speed else 0)
            else
                @intFromBool(visible);
            for (0..ticks) |_| self.sprite.tick(clip);
            tick_count = ticks;
        }
        if (!player) self.motion.tick();
        return tick_count;
    }

    pub fn setVariant(self: *Avatar, content: anytype, variant: u8) !void {
        const animation = content.animation(self.graphic) orelse return error.UnknownAudienceGraphic;
        if (variant > 3) return error.UnsupportedAudienceVariant;
        self.variant = variant;
        self.released = false;
        self.sprite = SpriteAnimation.start(animation.clips[variant]);
    }
    pub fn face(self: *Avatar, content: anytype, direction: Direction) !void {
        const variant: u8 = switch (direction) {
            .down => 0,
            .up => 1,
            .left => 2,
            .right => 3,
        };
        self.orientation_flags = switch (variant) {
            0 => self.orientation_flags & 2,
            1 => self.orientation_flags | 1,
            2 => self.orientation_flags & 1,
            3 => self.orientation_flags | 2,
            else => unreachable,
        };
        if (self.variant != variant) try self.setVariant(content, variant);
    }
};
pub const Point = struct { x: i32, y: i32 };
