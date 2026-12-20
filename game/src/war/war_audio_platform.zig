const std = @import("std");
const rl = @import("raylib");
const sound = @import("war_sound");
const zon = @import("zon_load");

pub const Platform = struct {
    const Music = struct { stream: ?rl.Music, restart_ticks: u32, volume: u8 };
    music: [std.enums.values(sound.Score).len]Music = @splat(.{ .stream = null, .restart_ticks = 0, .volume = 0 }),
    effects: [std.enums.values(sound.Cue).len]?rl.Sound = @splat(null),
    transport: sound.Transport = .{},

    pub fn openForPlayback(io: std.Io, allocator: std.mem.Allocator, root: []const u8, device: bool) !Platform {
        return openForPlaybackWithOptions(io, allocator, root, device, false);
    }

    pub fn openForPlaybackWithOptions(io: std.Io, allocator: std.mem.Allocator, root: []const u8, device: bool, allow_modified: bool) !Platform {
        return openWithOptions(io, allocator, root, device, allow_modified) catch |err| switch (err) {
            error.WarAudioNotInstalled => {
                if (device) std.log.warn("War audio is missing from the content package. Use compile-war-audio to add audio/war.", .{});
                return .{};
            },
            else => return err,
        };
    }

    /// Headless checks traverse exactly the same package and WAV validation path.
    pub fn open(io: std.Io, allocator: std.mem.Allocator, root: []const u8, device: bool) !Platform {
        return openWithOptions(io, allocator, root, device, false);
    }

    pub fn openWithOptions(io: std.Io, allocator: std.mem.Allocator, root: []const u8, device: bool, allow_modified: bool) !Platform {
        const folder = try std.fs.path.join(allocator, &.{ root, "audio/war" });
        defer allocator.free(folder);
        var dir = std.Io.Dir.cwd().openDir(io, folder, .{}) catch |err| switch (err) {
            error.FileNotFound => return error.WarAudioNotInstalled,
            else => return err,
        };
        defer dir.close(io);
        const bytes = try dir.readFileAlloc(io, "war.zon", allocator, .limited(16384));
        defer allocator.free(bytes);
        const parsed = try zon.parseFromSlice(sound.Manifest, allocator, bytes, .{});
        defer parsed.deinit();
        try parsed.value.validate();
        var self: Platform = .{};
        errdefer self.deinit();
        for (parsed.value.tracks, &self.music) |track, *music| {
            const name = sound.filename(@backingInt(track.score));
            if (!allow_modified) try verify(io, allocator, dir, &name, track.file, 37800);
            music.* = .{ .stream = null, .restart_ticks = track.restart_ticks, .volume = track.volume };
            if (device) {
                const path = try std.fs.path.joinZ(allocator, &.{ folder, &name });
                defer allocator.free(path);
                var stream = try rl.loadMusicStream(path);
                stream.looping = false;
                music.stream = stream;
            }
        }
        for (parsed.value.effects, &self.effects) |effect, *voice| {
            const name = sound.filename(@backingInt(effect.cue));
            if (!allow_modified) try verify(io, allocator, dir, &name, effect.file, 44100);
            if (device) {
                const path = try std.fs.path.joinZ(allocator, &.{ folder, &name });
                defer allocator.free(path);
                voice.* = try rl.loadSound(path);
            }
        }
        return self;
    }

    fn verify(io: std.Io, allocator: std.mem.Allocator, dir: std.Io.Dir, name: []const u8, file: sound.File, rate: u32) !void {
        const bytes = try dir.readFileAlloc(io, name, allocator, .limited(@as(usize, file.frames) * 4 + 45));
        defer allocator.free(bytes);
        file.check(bytes, rate) catch |err| {
            std.log.err("audio/war/{s}: {s}", .{ name, @errorName(err) });
            return err;
        };
    }

    fn musicForScore(self: *Platform, score: sound.Score) *Music {
        return &self.music[@backingInt(score) - @backingInt(sound.Score.battle)];
    }

    pub fn update(self: *Platform, session: anytype, volume: f32, effects_volume: f32) void {
        const request: sound.Request = .{ .selector = session.engine.scenario.selector, .attempt = session.engine.attempt_id, .score = session.score };
        const previous = self.transport.active;
        const music = self.musicForScore(request.score);
        const batch = session.takeSounds();
        if (music.restart_ticks == 0) return;
        const action = self.transport.advance(request, music.restart_ticks);
        if (action != .playing) {
            if (action == .start) for (self.effects) |voice| {
                if (voice) |playing| rl.stopSound(playing);
            };
            if (previous) |old| if (self.musicForScore(old.score).stream) |stream| rl.stopMusicStream(stream);
            if (music.stream) |stream| {
                rl.seekMusicStream(stream, 0);
                rl.playMusicStream(stream);
            }
        }
        if (music.stream) |stream| {
            rl.setMusicVolume(stream, volume * @as(f32, @floatFromInt(music.volume)) / 127);
            rl.updateMusicStream(stream);
        }
        for (self.effects) |voice| if (voice) |playing| {
            rl.setSoundVolume(playing, effects_volume);
        };
        for (batch.slice()) |cue| {
            if (self.effects[std.enums.EnumIndexer(sound.Cue).indexOf(cue)]) |playing| {
                rl.stopSound(playing);
                rl.playSound(playing);
            }
        }
    }

    pub fn deinit(self: *Platform) void {
        for (self.effects) |voice| if (voice) |playing| {
            rl.stopSound(playing);
            rl.unloadSound(playing);
        };
        for (self.music) |music| if (music.stream) |stream| {
            rl.stopMusicStream(stream);
            rl.unloadMusicStream(stream);
        };
        self.* = .{};
    }
};

test "older packages can enter war and incomplete audio packages report errors" {
    const io = std.testing.io;
    const allocator = std.testing.allocator;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    var path: [std.Io.Dir.max_path_bytes]u8 = undefined;
    const len = try tmp.dir.realPath(io, &path);
    const root = path[0..len];
    try std.testing.expectError(error.WarAudioNotInstalled, Platform.open(io, allocator, root, false));
    var legacy = try Platform.openForPlayback(io, allocator, root, false);
    defer legacy.deinit();
    try std.testing.expectEqual(0, legacy.music[0].restart_ticks);
    try tmp.dir.createDirPath(io, "audio/war");
    try std.testing.expectError(error.FileNotFound, Platform.openForPlayback(io, allocator, root, false));
}
