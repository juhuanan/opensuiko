//! Candidate STR movie playback (SJV1 PNG frames + WAV audio stream).
const std = @import("std");
const rl = @import("raylib");
const raylib_app = @import("raylib_app");
const title_mod = @import("pause_menu").title;

const archive = @import("movie_archive.zig");

pub const MoviePlayer = struct {
    io: std.Io,
    allocator: std.mem.Allocator,
    root: []const u8,
    audio_ready: bool,
    active_stage: ?title_mod.MovieStage = null,
    s2_active: bool = false,
    file: ?std.Io.File = null,
    entries: []archive.Frame = &.{},
    fps: u16 = 15,
    width: i32 = 320,
    height: i32 = 240,
    jpeg_buf: []u8 = &.{},
    texture: ?rl.Texture2D = null,
    loaded_frame: ?usize = null,
    music: ?rl.Music = null,
    has_video_frame: bool = false,
    missing_stage: ?title_mod.MovieStage = null,

    pub fn init(io: std.Io, allocator: std.mem.Allocator, root: []const u8, audio_ready: bool) MoviePlayer {
        return .{
            .io = io,
            .allocator = allocator,
            .root = root,
            .audio_ready = audio_ready,
        };
    }

    pub fn deinit(self: *MoviePlayer) void {
        self.stop();
        if (self.texture) |tex| rl.unloadTexture(tex);
        self.texture = null;
    }

    pub fn stop(self: *MoviePlayer) void {
        if (self.music) |m| {
            rl.stopMusicStream(m);
            rl.unloadMusicStream(m);
            self.music = null;
        }
        if (self.file) |f| {
            f.close(self.io);
            self.file = null;
        }
        if (self.entries.len != 0) {
            self.allocator.free(self.entries);
            self.entries = &.{};
        }
        if (self.jpeg_buf.len != 0) {
            self.allocator.free(self.jpeg_buf);
            self.jpeg_buf = &.{};
        }
        self.active_stage = null;
        self.s2_active = false;
        self.loaded_frame = null;
        self.has_video_frame = false;
    }

    pub fn sync(self: *MoviePlayer, phase_is_movie: bool, spec: title_mod.MovieSpec, movie_tick: u32, volume: f32) void {
        const stage = spec.stage;
        if (!phase_is_movie) {
            if (self.active_stage != null or self.music != null) self.stop();
            return;
        }
        if (self.active_stage != stage) {
            if (self.missing_stage == stage) return;
            self.loadStage(spec, volume) catch |err| {
                std.log.warn("Movie playback unavailable for {s}: {s}", .{ @tagName(stage), @errorName(err) });
                self.stop();
                self.missing_stage = stage;
                return;
            };
        }
        if (self.music) |m| {
            rl.setMusicVolume(m, volume);
            rl.updateMusicStream(m);
        }
        if (self.entries.len == 0 or self.file == null) return;
        var frame_index: usize = spec.frameAtTick(movie_tick);
        const s2 = std.mem.eql(u8, spec.id, title_mod.s2_opening.id);
        if (!s2) if (self.music) |m| {
            if (rl.isMusicStreamPlaying(m)) {
                const played = rl.getMusicTimePlayed(m);
                if (played >= 0) {
                    frame_index = @intFromFloat(played * @as(f32, @floatFromInt(self.fps)));
                }
            }
        };
        frame_index = @min(frame_index, self.entries.len - 1);
        if (s2) frame_index = @min(frame_index, spec.frames - 1);
        if (self.loaded_frame == frame_index) return;
        self.decodeFrame(frame_index) catch |err| {
            std.log.warn("Movie frame {d} failed: {s}", .{ frame_index, @errorName(err) });
        };
    }

    pub fn draw(self: *const MoviePlayer) bool {
        if (!self.has_video_frame) return false;
        const tex = self.texture orelse return false;
        const s2 = self.s2_active;
        rl.drawTexturePro(
            tex,
            .{ .x = 0, .y = 0, .width = @floatFromInt(tex.width), .height = @floatFromInt(tex.height) },
            .{ .x = 0, .y = if (s2) 16 else 0, .width = 640, .height = if (s2) 448 else 480 },
            .{ .x = 0, .y = 0 },
            0,
            .white,
        );
        return true;
    }

    fn loadStage(self: *MoviePlayer, spec: title_mod.MovieSpec, volume: f32) !void {
        self.stop();
        self.missing_stage = null;
        const s2 = std.mem.eql(u8, spec.id, title_mod.s2_opening.id);
        const rel_vid = try std.fmt.allocPrint(self.allocator, "video/{s}.sjv", .{spec.id});
        defer self.allocator.free(rel_vid);
        const full_vid = try std.fs.path.join(self.allocator, &.{ self.root, rel_vid });
        defer self.allocator.free(full_vid);

        var file_owned = true;
        const file = try std.Io.Dir.cwd().openFile(self.io, full_vid, .{ .mode = .read_only, .allow_directory = false });
        errdefer if (file_owned) file.close(self.io);

        const index = try archive.Index.load(self.allocator, self.io, file, if (s2) archive.s2_opening else null);
        const entries = index.frames;
        var entries_owned = true;
        errdefer if (entries_owned) self.allocator.free(entries);
        const width = index.format.width;
        const height = index.format.height;
        const fps = index.format.fps;
        var jpeg_buf_owned = true;
        const jpeg_buf = try self.allocator.alloc(u8, index.max_frame);
        errdefer if (jpeg_buf_owned) self.allocator.free(jpeg_buf);

        if (self.texture) |tex| {
            if (tex.width != width or tex.height != height) {
                rl.unloadTexture(tex);
                self.texture = null;
            }
        }
        if (self.texture == null) {
            const pixels = try self.allocator.alloc(u8, @as(usize, width) * @as(usize, height) * 4);
            defer self.allocator.free(pixels);
            @memset(pixels, 0);
            const tex = try rl.loadTextureFromImage(.{
                .data = pixels.ptr,
                .width = @intCast(width),
                .height = @intCast(height),
                .mipmaps = 1,
                .format = .uncompressed_r8g8b8a8,
            });
            rl.setTextureFilter(tex, .point);
            self.texture = tex;
        }

        if (self.audio_ready) {
            const rel_wav = try std.fmt.allocPrint(self.allocator, "video/{s}.wav", .{spec.id});
            defer self.allocator.free(rel_wav);
            const full_wav = try raylib_app.joinSentinelPath(self.allocator, self.root, rel_wav);
            defer self.allocator.free(full_wav);
            if (rl.loadMusicStream(full_wav)) |loaded| {
                var stream = loaded;
                stream.looping = false;
                rl.setMusicVolume(stream, volume);
                rl.playMusicStream(stream);
                self.music = stream;
            } else |_| {}
        }

        self.file = file;
        file_owned = false;
        self.entries = entries;
        entries_owned = false;
        self.jpeg_buf = jpeg_buf;
        jpeg_buf_owned = false;
        self.fps = fps;
        self.width = @intCast(width);
        self.height = @intCast(height);
        self.active_stage = spec.stage;
        self.s2_active = s2;
        self.loaded_frame = null;
        self.has_video_frame = false;
        try self.decodeFrame(0);
    }

    fn decodeFrame(self: *MoviePlayer, index: usize) !void {
        const entry = self.entries[index];
        const slice = self.jpeg_buf[0..entry.size];
        if (try self.file.?.readPositionalAll(self.io, slice, entry.offset) != slice.len) return error.ShortMovieFrame;
        var image = try rl.loadImageFromMemory(".png", slice);
        defer rl.unloadImage(image);
        if (image.width != self.width or image.height != self.height) return error.UnexpectedMovieDimensions;
        if (image.format != .uncompressed_r8g8b8a8) {
            rl.imageFormat(&image, .uncompressed_r8g8b8a8);
        }
        rl.updateTexture(self.texture.?, image.data);
        self.loaded_frame = index;
        self.has_video_frame = true;
    }
};
