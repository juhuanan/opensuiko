const std = @import("std");
pub const filename = "settings.zon";

pub const Scaling = enum {
    integer,
    fit,

    pub fn label(self: Scaling) []const u8 {
        return switch (self) {
            .integer => "Integer",
            .fit => "Fit screen",
        };
    }
};

pub const RefreshRate = enum {
    hz60,
    display,
    hz120,
    hz240,

    pub fn label(self: RefreshRate) []const u8 {
        return switch (self) {
            .hz60 => "60 Hz",
            .display => "Display",
            .hz120 => "120 Hz",
            .hz240 => "240 Hz",
        };
    }

    pub fn step(self: RefreshRate, increase: bool) RefreshRate {
        const values = [_]RefreshRate{ .hz60, .display, .hz120, .hz240 };
        var idx: usize = 0;
        for (values, 0..) |v, i| {
            if (v == self) {
                idx = i;
                break;
            }
        }
        return if (increase)
            values[(idx + 1) % values.len]
        else
            values[(idx + values.len - 1) % values.len];
    }
};

pub const ShaderId = struct {
    buf: [64]u8 = initBuf("none"),
    len: u8 = 4,

    fn initBuf(comptime s: []const u8) [64]u8 {
        var b: [64]u8 = @splat(0);
        @memcpy(b[0..s.len], s);
        return b;
    }

    pub fn fromSlice(text: []const u8) ShaderId {
        var out: ShaderId = .{ .buf = @splat(0), .len = 0 };
        const src = if (text.len == 0) "none" else text;
        const n = @min(src.len, out.buf.len);
        @memcpy(out.buf[0..n], src[0..n]);
        out.len = @intCast(n);
        return out;
    }

    pub fn slice(self: *const ShaderId) []const u8 {
        return if (self.len == 0) "none" else self.buf[0..self.len];
    }
};

pub const builtin_shader_ids = [_][]const u8{
    "none",
    "sharp-bilinear",
    "crt-scanlines",
    "crt-trinitron",
    "crt-glow",
    "crt-beam",
    "crt-lottes",
    "crt-hyllian",
    "crt-blurbusters",
};

pub fn defaultShaderLabel(id: []const u8) []const u8 {
    if (id.len == 0 or std.mem.eql(u8, id, "none")) return "None";
    if (std.mem.eql(u8, id, "sharp-bilinear")) return "Sharp Bilinear";
    if (std.mem.eql(u8, id, "crt-scanlines")) return "CRT PVM";
    if (std.mem.eql(u8, id, "crt-trinitron")) return "CRT Trinitron";
    if (std.mem.eql(u8, id, "crt-glow")) return "CRT Glow";
    if (std.mem.eql(u8, id, "crt-beam")) return "CRT Beam Sim";
    if (std.mem.eql(u8, id, "crt-lottes")) return "CRT Lottes";
    if (std.mem.eql(u8, id, "crt-hyllian")) return "CRT Hyllian";
    if (std.mem.eql(u8, id, "crt-blurbusters")) return "CRT Blur Busters";
    return id;
}

pub const Controls = enum {
    classic,
    modern,
    ergonomic,

    pub fn label(self: Controls) []const u8 {
        return switch (self) {
            .classic => "Classic (Z/X)",
            .modern => "Modern (Space)",
            .ergonomic => "WASD + J/K",
        };
    }

    pub fn step(self: Controls, increase: bool) Controls {
        const vals = [_]Controls{ .classic, .modern, .ergonomic };
        var idx: usize = 0;
        for (vals, 0..) |v, i| if (v == self) {
            idx = i;
            break;
        };
        return if (increase) vals[(idx + 1) % vals.len] else vals[(idx + vals.len - 1) % vals.len];
    }
};

pub const Value = struct {
    schema: []const u8 = "suikoden-settings/1",
    music: u8 = 8,
    effects: u8 = 8,
    fullscreen: bool = false,
    vsync: bool = true,
    widescreen: bool = false,
    scaling: Scaling = .integer,
    refresh_rate: RefreshRate = .hz60,
    shader: ShaderId = .{},
    controls: Controls = .classic,

    pub fn validate(self: Value) !void {
        if (!std.mem.eql(u8, self.schema, "suikoden-settings/1")) return error.UnsupportedSettings;
        if (self.music > 10 or self.effects > 10) return error.InvalidVolume;
    }
    pub fn adjust(self: *Value, row: usize, increase: bool) void {
        switch (row) {
            0 => self.music = if (increase) @min(10, self.music +| 1) else self.music -| 1,
            1 => self.effects = if (increase) @min(10, self.effects +| 1) else self.effects -| 1,
            2 => self.fullscreen = !self.fullscreen,
            3 => self.vsync = !self.vsync,
            4 => self.widescreen = !self.widescreen,
            5 => self.scaling = if (self.scaling == .integer) .fit else .integer,
            6 => self.refresh_rate = self.refresh_rate.step(increase),
            7 => {
                const cur = self.shader.slice();
                var idx: usize = 0;
                for (builtin_shader_ids, 0..) |id, i| {
                    if (std.mem.eql(u8, id, cur)) {
                        idx = i;
                        break;
                    }
                }
                const next = if (increase)
                    (idx + 1) % builtin_shader_ids.len
                else
                    (idx + builtin_shader_ids.len - 1) % builtin_shader_ids.len;
                self.shader = ShaderId.fromSlice(builtin_shader_ids[next]);
            },
            8 => self.controls = self.controls.step(increase),
            else => {},
        }
    }
    pub fn musicVolume(self: Value) f32 {
        return @as(f32, @floatFromInt(self.music)) / 10;
    }
    pub fn effectsVolume(self: Value) f32 {
        return @as(f32, @floatFromInt(self.effects)) / 10;
    }
};

const Wire = struct {
    schema: []const u8 = "suikoden-settings/1",
    music: u8 = 8,
    effects: u8 = 8,
    fullscreen: bool = false,
    vsync: bool = true,
    widescreen: bool = false,
    scaling: Scaling = .integer,
    refresh_rate: RefreshRate = .hz60,
    shader: []const u8 = "none",
    controls: Controls = .classic,
};

pub fn read(io: std.Io, allocator: std.mem.Allocator, directory: std.Io.Dir) !Value {
    const bytes = try directory.readFileAlloc(io, filename, allocator, .limited(4096));
    defer allocator.free(bytes);
    const source = try allocator.allocSentinel(u8, bytes.len, 0);
    defer allocator.free(source);
    @memcpy(source, bytes);
    var diagnostics: std.zon.parse.Diagnostics = undefined;
    var arena = std.heap.ArenaAllocator.init(allocator);
    defer arena.deinit();
    const wire = try std.zon.parse.fromSlice(Wire, .{
        .gpa = allocator,
        .arena = arena.allocator(),
        .source = source,
        .diagnostics = &diagnostics,
    });
    var value: Value = .{
        .schema = wire.schema,
        .music = wire.music,
        .effects = wire.effects,
        .fullscreen = wire.fullscreen,
        .vsync = wire.vsync,
        .widescreen = wire.widescreen,
        .scaling = wire.scaling,
        .refresh_rate = wire.refresh_rate,
        .shader = ShaderId.fromSlice(wire.shader),
        .controls = wire.controls,
    };
    try value.validate();
    value.schema = "suikoden-settings/1";
    return value;
}

pub fn write(io: std.Io, allocator: std.mem.Allocator, directory: std.Io.Dir, value: Value) !void {
    try value.validate();
    const wire: Wire = .{
        .schema = value.schema,
        .music = value.music,
        .effects = value.effects,
        .fullscreen = value.fullscreen,
        .vsync = value.vsync,
        .widescreen = value.widescreen,
        .scaling = value.scaling,
        .refresh_rate = value.refresh_rate,
        .shader = value.shader.slice(),
        .controls = value.controls,
    };
    const bytes = try std.fmt.allocPrint(allocator, "{f}", .{std.zon.fmt(wire, .{})});
    defer allocator.free(bytes);
    var atomic = try directory.createFileAtomic(io, filename, .{ .replace = true });
    defer atomic.deinit(io);
    try atomic.file.writeStreamingAll(io, bytes);
    try atomic.file.sync(io);
    try atomic.replace(io);
}
