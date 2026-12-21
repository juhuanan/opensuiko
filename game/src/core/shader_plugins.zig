//! Headless shader plugin manifest parser, validator, and directory scanner.
//!
//! Zero raylib dependency: safe to import from headless tools, settings, and unit tests.
//! Plugins use the portable `"opensuiko-shader/1"` ZON manifest plus GLSL 330 fragment
//! shader files, discovered in override order:
//!   1. Embedded built-in presets (`builtin_shaders`)
//!   2. Bundled `assets/shaders/` directories near the executable / workspace
//!   3. User drop-in directory (`OPENSUIKO_SHADERS`, or OS app-support `OpenSuiko/shaders`)
const std = @import("std");
const builtin = @import("builtin");
const builtin_shaders = @import("builtin_shaders");

pub const schema_version = "opensuiko-shader/1";
pub const manifest_filename = "shader.zon";
pub const max_passes: usize = 8;
pub const max_textures: usize = 4;
pub const max_params: usize = 16;
pub const max_manifest_bytes: usize = 64 * 1024;
pub const max_shader_bytes: usize = 512 * 1024;

pub const PassScale = enum {
    /// Canvas source resolution (`640x480` or `852x480`). Ideal for fast blur/bloom/NTSC pre-passes.
    source,
    /// Half of the final output viewport resolution.
    half,
    /// Full final output viewport resolution (physical pixels when HighDPI is enabled).
    viewport,
};

pub const FilterMode = enum {
    point,
    bilinear,
};

pub const PassSpec = struct {
    fragment: []const u8,
    scale: PassScale = .viewport,
    filter: FilterMode = .bilinear,
};

pub const TextureSpec = struct {
    uniform: []const u8,
    path: []const u8,
    filter: FilterMode = .bilinear,
};

pub const ParamSpec = struct {
    uniform: []const u8,
    label: []const u8 = "",
    default: f32 = 0.0,
    min: f32 = 0.0,
    max: f32 = 1.0,
    step: f32 = 0.05,
};

pub const Manifest = struct {
    schema: []const u8 = schema_version,
    id: []const u8,
    name: []const u8,
    author: []const u8 = "Custom",
    passes: []const PassSpec,
    textures: []const TextureSpec = &.{},
    params: []const ParamSpec = &.{},
};

pub const SourceKind = enum {
    builtin,
    bundled_dir,
    user_dir,
};

pub const LoadedPass = struct {
    fragment_name: []const u8,
    fragment_source: [:0]const u8,
    scale: PassScale,
    filter: FilterMode,
};

pub const LoadedTexture = struct {
    uniform: [:0]const u8,
    file_path: [:0]const u8,
    filter: FilterMode,
};

pub const LoadedParam = struct {
    uniform: [:0]const u8,
    label: []const u8,
    value: f32,
    min: f32,
    max: f32,
    step: f32,
};

pub const Plugin = struct {
    id: []const u8,
    name: []const u8,
    author: []const u8,
    source: SourceKind,
    dir_path: ?[]const u8,
    passes: []const LoadedPass,
    textures: []const LoadedTexture,
    params: []const LoadedParam,
};

pub const Catalog = struct {
    arena: std.heap.ArenaAllocator,
    plugins: []const Plugin,
    user_dir: ?[]const u8,

    pub fn deinit(self: *Catalog) void {
        self.arena.deinit();
        self.* = undefined;
    }

    pub fn findById(self: *const Catalog, id: []const u8) ?*const Plugin {
        if (id.len == 0 or std.mem.eql(u8, id, "none")) return null;
        for (self.plugins) |*plugin| {
            if (std.mem.eql(u8, plugin.id, id)) return plugin;
        }
        return null;
    }

    pub fn indexOfId(self: *const Catalog, id: []const u8) ?usize {
        if (id.len == 0 or std.mem.eql(u8, id, "none")) return null;
        for (self.plugins, 0..) |plugin, i| {
            if (std.mem.eql(u8, plugin.id, id)) return i;
        }
        return null;
    }

    /// Cycle through `"none"` followed by all discovered plugins in order.
    pub fn stepId(self: *const Catalog, current_id: []const u8, forward: bool) []const u8 {
        const total = self.plugins.len + 1;
        if (total <= 1) return "none";
        const cur_idx: usize = if (self.indexOfId(current_id)) |idx| idx + 1 else 0;
        const next_idx: usize = if (forward)
            (cur_idx + 1) % total
        else
            (cur_idx + total - 1) % total;
        if (next_idx == 0) return "none";
        return self.plugins[next_idx - 1].id;
    }

    pub fn displayName(self: *const Catalog, id: []const u8) []const u8 {
        if (id.len == 0 or std.mem.eql(u8, id, "none")) return "None";
        if (self.findById(id)) |p| return p.name;
        return id;
    }
};

pub const ValidationError = error{
    UnsupportedShaderSchema,
    InvalidShaderId,
    EmptyShaderName,
    MissingShaderPasses,
    TooManyShaderPasses,
    TooManyShaderTextures,
    TooManyShaderParams,
    UnsafeRelativePath,
    InvalidUniformName,
    InvalidParamRange,
    MissingShaderFile,
};

pub fn isSafeId(id: []const u8) bool {
    if (id.len == 0 or id.len > 63) return false;
    if (std.mem.eql(u8, id, "none")) return false;
    for (id) |c| {
        const ok = (c >= 'a' and c <= 'z') or (c >= 'A' and c <= 'Z') or (c >= '0' and c <= '9') or c == '-' or c == '_';
        if (!ok) return false;
    }
    return true;
}

pub fn isSafeRelPath(rel: []const u8) bool {
    if (rel.len == 0 or rel.len > 256) return false;
    if (rel[0] == '/' or rel[0] == '\\') return false;
    if (rel.len >= 2 and rel[1] == ':') return false;
    var it = std.mem.tokenizeAny(u8, rel, "/\\");
    var count: usize = 0;
    while (it.next()) |seg| {
        if (std.mem.eql(u8, seg, "..") or std.mem.eql(u8, seg, ".")) return false;
        count += 1;
    }
    return count > 0;
}

pub fn isValidUniform(name: []const u8) bool {
    if (name.len == 0 or name.len > 64) return false;
    for (name, 0..) |c, i| {
        const alpha = (c >= 'a' and c <= 'z') or (c >= 'A' and c <= 'Z') or c == '_';
        const digit = c >= '0' and c <= '9';
        if (i == 0 and !alpha) return false;
        if (!alpha and !digit) return false;
    }
    return true;
}

pub fn validateManifest(m: Manifest) ValidationError!void {
    if (!std.mem.eql(u8, m.schema, schema_version)) return error.UnsupportedShaderSchema;
    if (!isSafeId(m.id)) return error.InvalidShaderId;
    if (m.name.len == 0) return error.EmptyShaderName;
    if (m.passes.len == 0) return error.MissingShaderPasses;
    if (m.passes.len > max_passes) return error.TooManyShaderPasses;
    if (m.textures.len > max_textures) return error.TooManyShaderTextures;
    if (m.params.len > max_params) return error.TooManyShaderParams;
    for (m.passes) |pass| {
        if (!isSafeRelPath(pass.fragment)) return error.UnsafeRelativePath;
    }
    for (m.textures) |tex| {
        if (!isValidUniform(tex.uniform)) return error.InvalidUniformName;
        if (!isSafeRelPath(tex.path)) return error.UnsafeRelativePath;
    }
    for (m.params) |param| {
        if (!isValidUniform(param.uniform)) return error.InvalidUniformName;
        if (param.min > param.max) return error.InvalidParamRange;
    }
}

pub fn parseManifestAlloc(allocator: std.mem.Allocator, zon_bytes: []const u8) !Manifest {
    const source = try allocator.allocSentinel(u8, zon_bytes.len, 0);
    defer allocator.free(source);
    @memcpy(source, zon_bytes);
    var diagnostics: std.zon.parse.Diagnostics = undefined;
    const manifest = std.zon.parse.fromSlice(Manifest, .{
        .gpa = allocator,
        .arena = allocator,
        .source = source,
        .diagnostics = &diagnostics,
    }) catch return error.ParseZon;
    try validateManifest(manifest);
    return manifest;
}

pub fn defaultUserShadersDir(
    allocator: std.mem.Allocator,
    environ: ?*const std.process.Environ.Map,
) !?[]u8 {
    if (environ) |env| {
        if (env.get("OPENSUIKO_SHADERS")) |override| {
            if (override.len > 0) return try allocator.dupe(u8, override);
        }
        return switch (builtin.os.tag) {
            .macos => if (env.get("HOME")) |home|
                try std.fs.path.join(allocator, &.{ home, "Library", "Application Support", "OpenSuiko", "shaders" })
            else
                null,
            .windows => if (env.get("LOCALAPPDATA")) |appdata|
                try std.fs.path.join(allocator, &.{ appdata, "OpenSuiko", "shaders" })
            else
                null,
            else => if (env.get("XDG_DATA_HOME")) |xdg|
                try std.fs.path.join(allocator, &.{ xdg, "opensuiko", "shaders" })
            else if (env.get("HOME")) |home|
                try std.fs.path.join(allocator, &.{ home, ".local", "share", "opensuiko", "shaders" })
            else
                null,
        };
    }
    return null;
}

pub const user_guide_text =
    \\OpenSuiko Custom Shader Plugins (GLSL 330 + ZON)
    \\================================================
    \\
    \\Drop any custom shader plugin folder inside this directory, e.g.:
    \\
    \\  my-crt/
    \\    shader.zon
    \\    my_crt.fs
    \\
    \\Press F8 in-game to cycle shaders, or F9 to hot-reload after editing a .fs file!
    \\Using the same `.id` as a built-in shader overrides that built-in preset.
    \\
    \\Example shader.zon:
    \\  .{
    \\      .schema = "opensuiko-shader/1",
    \\      .id = "my-crt",
    \\      .name = "My Custom CRT",
    \\      .author = "You",
    \\      .passes = .{
    \\          .{ .fragment = "my_crt.fs", .scale = .viewport, .filter = .bilinear },
    \\      },
    \\      .params = .{
    \\          .{ .uniform = "u_scanline_strength", .label = "Scanlines", .default = 0.4, .min = 0.0, .max = 1.0, .step = 0.05 },
    \\      },
    \\  }
    \\
    \\Standard engine uniforms available to every fragment shader:
    \\  sampler2D texture0         - Current pass input (FBO orientation: v=1 top, v=0 bottom)
    \\  sampler2D u_original       - Original unshaded game canvas (for multi-pass bloom/halation)
    \\  sampler2D u_prev_frame     - Previous 60 Hz frame (allocated only if declared in shader)
    \\  sampler2D u_prev_frame2    - 2nd trailing 60 Hz frame (allocated only if declared in shader)
    \\  vec2      u_source_size    - Game canvas pixels (640x480 or 852x480)
    \\  vec2      u_logical_size   - Native retro resolution (320x240 or 426x240)
    \\  vec2      u_output_size    - Logical destination viewport rect on screen
    \\  vec2      u_render_size    - Physical pixel destination size (HighDPI/Retina aware)
    \\  float     u_time           - Elapsed seconds
    \\  int       u_frame          - Presented frame counter
    \\  int       u_subframe       - High-refresh subframe index (0..u_subframe_count-1)
    \\  int       u_subframe_count - Subframes per 60 Hz tick (1 at 60Hz, 2 at 120Hz, 4 at 240Hz)
    \\
;

pub fn ensureUserShadersDir(
    io: std.Io,
    allocator: std.mem.Allocator,
    environ: ?*const std.process.Environ.Map,
) ?[]u8 {
    const dir_path = (defaultUserShadersDir(allocator, environ) catch null) orelse return null;
    std.Io.Dir.cwd().createDirPath(io, dir_path) catch return dir_path;
    if (std.Io.Dir.cwd().openDir(io, dir_path, .{})) |opened| {
        var dir = opened;
        defer dir.close(io);
        if (dir.access(io, "HOW_TO_ADD_SHADERS.txt", .{})) |_| {} else |_| {
            dir.writeFile(io, .{ .sub_path = "HOW_TO_ADD_SHADERS.txt", .data = user_guide_text }) catch {};
        }
    } else |_| {}
    return dir_path;
}

fn loadBuiltinPlugin(a: std.mem.Allocator, pack: builtin_shaders.BuiltinPack) !Plugin {
    const manifest = try parseManifestAlloc(a, pack.manifest_zon);
    const passes = try a.alloc(LoadedPass, manifest.passes.len);
    for (manifest.passes, passes) |ps, *out| {
        var found: ?[]const u8 = null;
        for (pack.files) |f| {
            if (std.mem.eql(u8, f.rel_path, ps.fragment)) {
                found = f.bytes;
                break;
            }
        }
        const src = found orelse return error.MissingShaderFile;
        out.* = .{
            .fragment_name = ps.fragment,
            .fragment_source = try a.dupeSentinel(u8, src, 0),
            .scale = ps.scale,
            .filter = ps.filter,
        };
    }
    const params = try buildParams(a, manifest.params);
    return .{
        .id = manifest.id,
        .name = manifest.name,
        .author = manifest.author,
        .source = .builtin,
        .dir_path = null,
        .passes = passes,
        .textures = &.{},
        .params = params,
    };
}

fn buildParams(a: std.mem.Allocator, specs: []const ParamSpec) ![]const LoadedParam {
    const params = try a.alloc(LoadedParam, specs.len);
    for (specs, params) |sp, *out| {
        out.* = .{
            .uniform = try a.dupeSentinel(u8, sp.uniform, 0),
            .label = if (sp.label.len > 0) sp.label else sp.uniform,
            .value = std.math.clamp(sp.default, sp.min, sp.max),
            .min = sp.min,
            .max = sp.max,
            .step = if (sp.step > 0) sp.step else 0.05,
        };
    }
    return params;
}

pub fn loadPluginFromDir(
    io: std.Io,
    a: std.mem.Allocator,
    dir_path: []const u8,
    source_kind: SourceKind,
) !Plugin {
    var dir = try std.Io.Dir.cwd().openDir(io, dir_path, .{});
    defer dir.close(io);
    const zon_bytes = try dir.readFileAlloc(io, manifest_filename, a, .limited(max_manifest_bytes));
    const manifest = try parseManifestAlloc(a, zon_bytes);

    const passes = try a.alloc(LoadedPass, manifest.passes.len);
    for (manifest.passes, passes) |ps, *out| {
        const fs_bytes = dir.readFileAlloc(io, ps.fragment, a, .limited(max_shader_bytes)) catch return error.MissingShaderFile;
        out.* = .{
            .fragment_name = ps.fragment,
            .fragment_source = try a.dupeSentinel(u8, fs_bytes, 0),
            .scale = ps.scale,
            .filter = ps.filter,
        };
    }

    const textures = try a.alloc(LoadedTexture, manifest.textures.len);
    for (manifest.textures, textures) |ts, *out| {
        const full = try std.fs.path.join(a, &.{ dir_path, ts.path });
        out.* = .{
            .uniform = try a.dupeSentinel(u8, ts.uniform, 0),
            .file_path = try a.dupeSentinel(u8, full, 0),
            .filter = ts.filter,
        };
    }

    const params = try buildParams(a, manifest.params);
    return .{
        .id = manifest.id,
        .name = manifest.name,
        .author = manifest.author,
        .source = source_kind,
        .dir_path = try a.dupe(u8, dir_path),
        .passes = passes,
        .textures = textures,
        .params = params,
    };
}

fn upsertPlugin(a: std.mem.Allocator, list: *std.ArrayList(Plugin), plugin: Plugin) !void {
    for (list.items) |*existing| {
        if (std.mem.eql(u8, existing.id, plugin.id)) {
            existing.* = plugin;
            return;
        }
    }
    try list.append(a, plugin);
}

fn scanPluginsRoot(
    io: std.Io,
    a: std.mem.Allocator,
    root_path: []const u8,
    source_kind: SourceKind,
    list: *std.ArrayList(Plugin),
) void {
    var root = std.Io.Dir.cwd().openDir(io, root_path, .{ .iterate = true }) catch return;
    defer root.close(io);

    var names: std.ArrayList([]const u8) = .empty;
    var it = root.iterate();
    while (it.next(io) catch null) |entry| {
        if (entry.kind != .directory) continue;
        if (entry.name.len == 0 or entry.name[0] == '.') continue;
        names.append(a, a.dupe(u8, entry.name) catch continue) catch continue;
    }
    std.mem.sort([]const u8, names.items, {}, struct {
        fn less(_: void, lhs: []const u8, rhs: []const u8) bool {
            return std.mem.order(u8, lhs, rhs) == .lt;
        }
    }.less);

    for (names.items) |sub| {
        const sub_path = std.fs.path.join(a, &.{ root_path, sub }) catch continue;
        const plugin = loadPluginFromDir(io, a, sub_path, source_kind) catch |err| {
            if (!builtin.is_test and err != error.FileNotFound) {
                std.log.warn("Skipped shader plugin '{s}': {s}", .{ sub_path, @errorName(err) });
            }
            continue;
        };
        upsertPlugin(a, list, plugin) catch {};
    }
}

pub fn discover(
    io: std.Io,
    gpa: std.mem.Allocator,
    environ: ?*const std.process.Environ.Map,
    extra_roots: []const []const u8,
) !Catalog {
    var arena = std.heap.ArenaAllocator.init(gpa);
    errdefer arena.deinit();
    const a = arena.allocator();

    var list: std.ArrayList(Plugin) = .empty;

    // 1. Embedded built-in presets (guaranteed available even in single-file standalone runs).
    for (builtin_shaders.packs) |pack| {
        const plugin = loadBuiltinPlugin(a, pack) catch |err| {
            std.log.warn("Built-in shader '{s}' failed validation: {s}", .{ pack.id, @errorName(err) });
            continue;
        };
        try upsertPlugin(a, &list, plugin);
    }

    // 2. Bundled shaders directories near executable or workspace.
    if (std.process.executableDirPathAlloc(io, a)) |exe_dir| {
        const exe_rel_roots = [_][]const u8{
            "../Resources/assets/shaders",
            "Resources/assets/shaders",
            "assets/shaders",
        };
        for (exe_rel_roots) |rel| {
            if (std.fs.path.join(a, &.{ exe_dir, rel })) |full| {
                scanPluginsRoot(io, a, full, .bundled_dir, &list);
            } else |_| {}
        }
    } else |_| {}

    for ([_][]const u8{ "assets/shaders", "game/assets/shaders" }) |rel| {
        scanPluginsRoot(io, a, rel, .bundled_dir, &list);
    }

    // 3. Explicit caller roots (useful for tests or custom distributions).
    for (extra_roots) |root| {
        scanPluginsRoot(io, a, root, .user_dir, &list);
    }

    // 4. Writable per-user drop-in directory (highest precedence — overrides built-in by ID).
    const user_dir = ensureUserShadersDir(io, a, environ);
    if (user_dir) |ud| {
        scanPluginsRoot(io, a, ud, .user_dir, &list);
    }

    return .{
        .arena = arena,
        .plugins = try list.toOwnedSlice(a),
        .user_dir = user_dir,
    };
}

test "all embedded built-in shader packs parse and validate cleanly" {
    var cat = try discover(std.testing.io, std.testing.allocator, null, &.{});
    defer cat.deinit();
    try std.testing.expect(cat.plugins.len >= 8);
    try std.testing.expect(cat.findById("sharp-bilinear") != null);
    try std.testing.expect(cat.findById("crt-scanlines") != null);
    try std.testing.expect(cat.findById("crt-trinitron") != null);
    const glow = cat.findById("crt-glow") orelse return error.TestUnexpectedResult;
    try std.testing.expectEqual(@as(usize, 2), glow.passes.len);
    try std.testing.expectEqual(PassScale.source, glow.passes[0].scale);
    try std.testing.expectEqual(PassScale.viewport, glow.passes[1].scale);
    try std.testing.expect(cat.findById("crt-beam") != null);
    try std.testing.expect(cat.findById("crt-lottes") != null);
    try std.testing.expect(cat.findById("crt-hyllian") != null);
    try std.testing.expect(cat.findById("crt-blurbusters") != null);
    try std.testing.expectEqualStrings("sharp-bilinear", cat.stepId("none", true));
    try std.testing.expectEqualStrings("none", cat.stepId("sharp-bilinear", false));
}

test "manifest validation rejects path traversal and invalid IDs" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();

    try std.testing.expectError(error.UnsafeRelativePath, parseManifestAlloc(a,
        \\.{
        \\    .schema = "opensuiko-shader/1",
        \\    .id = "bad-path",
        \\    .name = "Bad",
        \\    .passes = .{ .{ .fragment = "../secret.fs" } },
        \\}
    ));
    try std.testing.expectError(error.InvalidShaderId, parseManifestAlloc(a,
        \\.{
        \\    .schema = "opensuiko-shader/1",
        \\    .id = "none",
        \\    .name = "Reserved",
        \\    .passes = .{ .{ .fragment = "ok.fs" } },
        \\}
    ));
    try std.testing.expectError(error.UnsupportedShaderSchema, parseManifestAlloc(a,
        \\.{
        \\    .schema = "opensuiko-shader/99",
        \\    .id = "future",
        \\    .name = "Future",
        \\    .passes = .{ .{ .fragment = "ok.fs" } },
        \\}
    ));
}

test "user drop-in directory discovers custom shader and overrides built-in by ID" {
    const io = std.testing.io;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    try tmp.dir.createDirPath(io, "custom-crt");
    try tmp.dir.writeFile(io, .{
        .sub_path = "custom-crt/shader.zon",
        .data =
        \\.{
        \\    .schema = "opensuiko-shader/1",
        \\    .id = "my-custom-crt",
        \\    .name = "My Custom CRT",
        \\    .author = "Tester",
        \\    .passes = .{ .{ .fragment = "main.fs", .scale = .viewport, .filter = .bilinear } },
        \\}
        ,
    });
    try tmp.dir.writeFile(io, .{
        .sub_path = "custom-crt/main.fs",
        .data = "#version 330\nin vec2 fragTexCoord;\nout vec4 finalColor;\nuniform sampler2D texture0;\nvoid main(){ finalColor = texture(texture0, fragTexCoord); }\n",
    });

    // Override built-in crt-trinitron with a custom version.
    try tmp.dir.createDirPath(io, "override-trinitron");
    try tmp.dir.writeFile(io, .{
        .sub_path = "override-trinitron/shader.zon",
        .data =
        \\.{
        \\    .schema = "opensuiko-shader/1",
        \\    .id = "crt-trinitron",
        \\    .name = "CRT Trinitron Custom",
        \\    .passes = .{ .{ .fragment = "main.fs" } },
        \\}
        ,
    });
    try tmp.dir.writeFile(io, .{
        .sub_path = "override-trinitron/main.fs",
        .data = "#version 330\nin vec2 fragTexCoord;\nout vec4 finalColor;\nuniform sampler2D texture0;\nvoid main(){ finalColor = texture(texture0, fragTexCoord); }\n",
    });

    // Malformed plugin folder must be safely skipped without breaking discovery.
    try tmp.dir.createDirPath(io, "broken-pack");
    try tmp.dir.writeFile(io, .{ .sub_path = "broken-pack/shader.zon", .data = ".{ invalid" });

    const root_real = try tmp.dir.realPathFileAlloc(io, ".", std.testing.allocator);
    defer std.testing.allocator.free(root_real);

    var cat = try discover(io, std.testing.allocator, null, &.{root_real});
    defer cat.deinit();

    const custom = cat.findById("my-custom-crt") orelse return error.TestUnexpectedResult;
    try std.testing.expectEqualStrings("My Custom CRT", custom.name);
    try std.testing.expectEqual(SourceKind.user_dir, custom.source);

    const overridden = cat.findById("crt-trinitron") orelse return error.TestUnexpectedResult;
    try std.testing.expectEqualStrings("CRT Trinitron Custom", overridden.name);
    try std.testing.expectEqual(SourceKind.user_dir, overridden.source);
}
