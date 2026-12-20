//! Pure-raylib multi-pass post-processing shader pipeline for OpenSuiko.
//!
//! Runs strictly on the presentation boundary (listed in RAYLIB_FILES):
//! - Compiles built-in and user drop-in `"opensuiko-shader/1"` packs on demand.
//! - Safely falls back to passthrough if any custom GLSL pass fails to compile.
//! - Caches `.source` / `.half` intermediate pre-passes on 60 Hz simulation ticks so
//!   120 Hz / 240 Hz displays only re-run the lightweight final scanout/beam pass.
//! - Supports `u_original`, lazy `u_prev_frame`, HighDPI `u_render_size`, extra PNG
//!   textures (auto-flipped to match FBO UV orientation), and `F9` live hot-reload.
const std = @import("std");
const rl = @import("raylib");
const shader_plugins = @import("shader_plugins");
const settings = @import("settings");

pub const PresentParams = struct {
    source_tex: rl.Texture2D,
    source_rect: rl.Rectangle,
    dest_rect: rl.Rectangle,
    logical_w: f32,
    logical_h: f32,
    render_scale_x: f32,
    render_scale_y: f32,
    time_seconds: f32,
    frame_index: i32,
    subframe_index: i32,
    subframe_count: i32,
    /// True when the underlying game canvas changed (e.g. a new 60 Hz tick ran).
    /// When false on high-refresh subframes, `.source` / `.half` pre-passes reuse their
    /// cached intermediate `RenderTexture2D` instead of redoing blur/bloom 240x/sec.
    source_dirty: bool,
    tint: rl.Color = .white,
};

const UniformLocs = struct {
    original: i32 = -1,
    prev_frame: i32 = -1,
    prev_frame2: i32 = -1,
    source_size: i32 = -1,
    logical_size: i32 = -1,
    output_size: i32 = -1,
    render_size: i32 = -1,
    time: i32 = -1,
    frame: i32 = -1,
    subframe: i32 = -1,
    subframe_count: i32 = -1,
};

const BoundParam = struct {
    loc: i32,
    param_idx: usize,
};

pub const ParamControl = struct {
    uniform_buf: [64]u8 = @splat(0),
    uniform_len: usize = 0,
    label_buf: [40]u8 = @splat(0),
    label_len: usize = 0,
    value: f32 = 0.0,
    default: f32 = 0.0,
    min: f32 = 0.0,
    max: f32 = 1.0,
    step: f32 = 0.05,

    pub fn uniformSlice(self: *const ParamControl) []const u8 {
        return self.uniform_buf[0..self.uniform_len];
    }

    pub fn labelSlice(self: *const ParamControl) []const u8 {
        return self.label_buf[0..self.label_len];
    }
};

const BoundTexture = struct {
    loc: i32,
    texture: rl.Texture2D,
};

const CompiledPass = struct {
    shader: rl.Shader,
    scale: shader_plugins.PassScale,
    filter: shader_plugins.FilterMode,
    locs: UniformLocs,
    params: [shader_plugins.max_params]BoundParam = undefined,
    param_len: usize = 0,
    extra_textures: [shader_plugins.max_textures]BoundTexture = undefined,
    extra_tex_len: usize = 0,
};

pub const Pipeline = struct {
    gpa: std.mem.Allocator,
    io: std.Io,
    environ: ?*const std.process.Environ.Map,
    catalog: shader_plugins.Catalog,

    active_id_buf: [64]u8 = @splat(0),
    active_id_len: usize = 0,
    active_name_buf: [64]u8 = @splat(0),
    active_name_len: usize = 0,

    passes: [shader_plugins.max_passes]CompiledPass = undefined,
    pass_len: usize = 0,
    param_controls: [shader_plugins.max_params]ParamControl = @splat(.{}),
    param_control_len: usize = 0,
    overrides: settings.ShaderOverrides = .{},
    tuner_open: bool = false,
    tuner_row: usize = 0,
    extra_tex_pool: [shader_plugins.max_textures]rl.Texture2D = undefined,
    extra_tex_pool_len: usize = 0,

    // Intermediate pass RenderTexture2Ds (allocated lazily only for passes 0..N-2).
    targets: [shader_plugins.max_passes]rl.RenderTexture2D = undefined,
    target_valid: [shader_plugins.max_passes]bool = @splat(false),
    prepass_primed: bool = false,

    // Optional trailing frame history targets (allocated only if shader declares `u_prev_frame` / `u_prev_frame2`).
    needs_prev_frame: bool = false,
    needs_prev_frame2: bool = false,
    history_rt: [2]?rl.RenderTexture2D = .{ null, null },
    history_head: u1 = 0,
    history_count: u8 = 0,

    status_buf: [128]u8 = @splat(0),
    status_len: usize = 0,
    status_ttl: f32 = 0.0,

    pub fn init(
        io: std.Io,
        gpa: std.mem.Allocator,
        environ: ?*const std.process.Environ.Map,
        initial_id: []const u8,
    ) !Pipeline {
        return initWithOverrides(io, gpa, environ, initial_id, .{});
    }

    pub fn initWithOverrides(
        io: std.Io,
        gpa: std.mem.Allocator,
        environ: ?*const std.process.Environ.Map,
        initial_id: []const u8,
        overrides: settings.ShaderOverrides,
    ) !Pipeline {
        const cat = try shader_plugins.discover(io, gpa, environ, &.{});
        var self: Pipeline = .{
            .gpa = gpa,
            .io = io,
            .environ = environ,
            .catalog = cat,
            .overrides = overrides,
        };
        self.setNone();
        _ = self.select(initial_id, false);
        return self;
    }

    pub fn deinit(self: *Pipeline) void {
        self.unloadActive();
        self.catalog.deinit();
        self.* = undefined;
    }

    pub fn activeId(self: *const Pipeline) []const u8 {
        return if (self.active_id_len == 0) "none" else self.active_id_buf[0..self.active_id_len];
    }

    pub fn activeName(self: *const Pipeline) []const u8 {
        return if (self.active_name_len == 0) "None" else self.active_name_buf[0..self.active_name_len];
    }

    pub fn isActive(self: *const Pipeline) bool {
        return self.pass_len > 0;
    }

    pub fn setStatus(self: *Pipeline, msg: []const u8, ttl_seconds: f32) void {
        const n = @min(msg.len, self.status_buf.len);
        @memcpy(self.status_buf[0..n], msg[0..n]);
        self.status_len = n;
        self.status_ttl = ttl_seconds;
    }

    pub fn tickStatus(self: *Pipeline, dt: f32) ?[]const u8 {
        if (self.status_ttl <= 0.0) return null;
        self.status_ttl = @max(0.0, self.status_ttl - dt);
        return if (self.status_len > 0) self.status_buf[0..self.status_len] else null;
    }

    fn setNone(self: *Pipeline) void {
        const none = "none";
        @memcpy(self.active_id_buf[0..none.len], none);
        self.active_id_len = none.len;
        const label = "None";
        @memcpy(self.active_name_buf[0..label.len], label);
        self.active_name_len = label.len;
    }

    fn unloadActive(self: *Pipeline) void {
        for (0..self.pass_len) |i| {
            rl.unloadShader(self.passes[i].shader);
        }
        self.pass_len = 0;
        self.param_control_len = 0;
        self.tuner_row = 0;
        for (0..self.extra_tex_pool_len) |i| {
            rl.unloadTexture(self.extra_tex_pool[i]);
        }
        self.extra_tex_pool_len = 0;
        for (0..shader_plugins.max_passes) |i| {
            if (self.target_valid[i]) {
                rl.unloadRenderTexture(self.targets[i]);
                self.target_valid[i] = false;
            }
        }
        for (&self.history_rt) |*slot| {
            if (slot.*) |rt| {
                rl.unloadRenderTexture(rt);
                slot.* = null;
            }
        }
        self.needs_prev_frame = false;
        self.needs_prev_frame2 = false;
        self.history_head = 0;
        self.history_count = 0;
        self.prepass_primed = false;
    }

    fn toRlFilter(mode: shader_plugins.FilterMode) rl.TextureFilter {
        return switch (mode) {
            .point => .point,
            .bilinear => .bilinear,
        };
    }

    /// Select and compile a shader plugin by ID (`"none"` disables post-processing).
    /// Returns true on success; on compile error logs and falls back safely to passthrough.
    pub fn select(self: *Pipeline, id: []const u8, announce: bool) bool {
        if (std.mem.eql(u8, self.activeId(), id) and (self.pass_len > 0 or std.mem.eql(u8, id, "none"))) {
            return true;
        }
        self.unloadActive();
        if (id.len == 0 or std.mem.eql(u8, id, "none")) {
            self.setNone();
            if (announce) self.setStatus("Shader: None", 2.0);
            return true;
        }

        const plugin = self.catalog.findById(id) orelse {
            std.log.warn("Post-shader '{s}' not found; using passthrough.", .{id});
            self.setNone();
            if (announce) self.setStatus("Shader not found -- using None", 2.5);
            return false;
        };

        const default_id = rl.gl.rlGetShaderIdDefault();
        var loaded_textures: [shader_plugins.max_textures]struct { uniform: [:0]const u8, tex: rl.Texture2D } = undefined;
        var loaded_tex_len: usize = 0;
        errdefer {
            for (0..loaded_tex_len) |ti| rl.unloadTexture(loaded_textures[ti].tex);
        }

        // Load optional external PNG textures (flipped vertically so UVs match FBO textures).
        for (plugin.textures) |ts| {
            if (loaded_tex_len >= shader_plugins.max_textures) break;
            var img = rl.loadImage(ts.file_path) catch {
                std.log.warn("Shader '{s}': failed to load texture '{s}'", .{ plugin.id, ts.file_path });
                continue;
            };
            defer rl.unloadImage(img);
            rl.imageFlipVertical(&img);
            const tex = rl.loadTextureFromImage(img) catch continue;
            rl.setTextureFilter(tex, toRlFilter(ts.filter));
            rl.setTextureWrap(tex, .clamp);
            loaded_textures[loaded_tex_len] = .{ .uniform = ts.uniform, .tex = tex };
            loaded_tex_len += 1;
        }

        var compiled_count: usize = 0;
        var needs_prev = false;
        var needs_prev2 = false;
        for (plugin.passes) |ps| {
            const shader = rl.loadShaderFromMemory(null, ps.fragment_source) catch {
                std.log.warn("Shader '{s}' pass '{s}' failed to load; falling back to passthrough.", .{ plugin.id, ps.fragment_name });
                self.cleanupPartial(compiled_count, loaded_textures[0..loaded_tex_len]);
                self.setNone();
                self.setStatus("Shader compile error -- reverted to None", 3.0);
                return false;
            };
            if (shader.id == 0 or shader.id == default_id) {
                if (shader.id != 0 and shader.id != default_id) rl.unloadShader(shader);
                std.log.warn("Shader '{s}' pass '{s}' failed GLSL compilation; falling back to passthrough.", .{ plugin.id, ps.fragment_name });
                self.cleanupPartial(compiled_count, loaded_textures[0..loaded_tex_len]);
                self.setNone();
                self.setStatus("Shader compile error -- reverted to None", 3.0);
                return false;
            }

            const locs: UniformLocs = .{
                .original = rl.getShaderLocation(shader, "u_original"),
                .prev_frame = rl.getShaderLocation(shader, "u_prev_frame"),
                .prev_frame2 = rl.getShaderLocation(shader, "u_prev_frame2"),
                .source_size = rl.getShaderLocation(shader, "u_source_size"),
                .logical_size = rl.getShaderLocation(shader, "u_logical_size"),
                .output_size = rl.getShaderLocation(shader, "u_output_size"),
                .render_size = rl.getShaderLocation(shader, "u_render_size"),
                .time = rl.getShaderLocation(shader, "u_time"),
                .frame = rl.getShaderLocation(shader, "u_frame"),
                .subframe = rl.getShaderLocation(shader, "u_subframe"),
                .subframe_count = rl.getShaderLocation(shader, "u_subframe_count"),
            };
            if (locs.prev_frame >= 0) needs_prev = true;
            if (locs.prev_frame2 >= 0) {
                needs_prev = true;
                needs_prev2 = true;
            }

            var pass: CompiledPass = .{
                .shader = shader,
                .scale = ps.scale,
                .filter = ps.filter,
                .locs = locs,
            };

            for (plugin.params, 0..) |param, p_idx| {
                const loc = rl.getShaderLocation(shader, param.uniform);
                if (loc >= 0 and pass.param_len < shader_plugins.max_params) {
                    pass.params[pass.param_len] = .{ .loc = loc, .param_idx = p_idx };
                    pass.param_len += 1;
                }
            }
            for (loaded_textures[0..loaded_tex_len]) |lt| {
                const loc = rl.getShaderLocation(shader, lt.uniform);
                if (loc >= 0 and pass.extra_tex_len < shader_plugins.max_textures) {
                    pass.extra_textures[pass.extra_tex_len] = .{ .loc = loc, .texture = lt.tex };
                    pass.extra_tex_len += 1;
                }
            }

            self.passes[compiled_count] = pass;
            compiled_count += 1;
        }

        self.pass_len = compiled_count;
        self.param_control_len = @min(plugin.params.len, shader_plugins.max_params);
        for (0..self.param_control_len) |pi| {
            const p = plugin.params[pi];
            const uniform_name: []const u8 = p.uniform;
            const initial_val = if (self.overrides.get(plugin.id, uniform_name)) |saved|
                std.math.clamp(saved, p.min, p.max)
            else
                p.value;
            var ctrl: ParamControl = .{
                .value = initial_val,
                .default = p.value,
                .min = p.min,
                .max = p.max,
                .step = p.step,
            };
            const un = @min(uniform_name.len, ctrl.uniform_buf.len);
            @memcpy(ctrl.uniform_buf[0..un], uniform_name[0..un]);
            ctrl.uniform_len = un;
            const ln = @min(p.label.len, ctrl.label_buf.len);
            @memcpy(ctrl.label_buf[0..ln], p.label[0..ln]);
            ctrl.label_len = ln;
            self.param_controls[pi] = ctrl;
        }
        self.tuner_row = 0;
        for (0..loaded_tex_len) |ti| {
            self.extra_tex_pool[ti] = loaded_textures[ti].tex;
        }
        self.extra_tex_pool_len = loaded_tex_len;
        self.needs_prev_frame = needs_prev;
        self.needs_prev_frame2 = needs_prev2;
        self.history_head = 0;
        self.history_count = 0;
        self.prepass_primed = false;

        const id_n = @min(plugin.id.len, self.active_id_buf.len);
        @memcpy(self.active_id_buf[0..id_n], plugin.id[0..id_n]);
        self.active_id_len = id_n;
        const name_n = @min(plugin.name.len, self.active_name_buf.len);
        @memcpy(self.active_name_buf[0..name_n], plugin.name[0..name_n]);
        self.active_name_len = name_n;

        if (announce) {
            var msg_buf: [128]u8 = undefined;
            const msg = std.fmt.bufPrint(&msg_buf, "Shader: {s}", .{plugin.name}) catch "Shader switched";
            self.setStatus(msg, 2.2);
        }
        return true;
    }

    fn cleanupPartial(self: *Pipeline, compiled_count: usize, loaded_tex: anytype) void {
        for (0..compiled_count) |i| rl.unloadShader(self.passes[i].shader);
        for (loaded_tex) |lt| rl.unloadTexture(lt.tex);
    }

    /// Rescan disk shader plugins and recompile the currently active shader (`F9` hot-reload).
    pub fn reload(self: *Pipeline) void {
        var keep_id: [64]u8 = @splat(0);
        const keep_len = self.active_id_len;
        @memcpy(keep_id[0..keep_len], self.active_id_buf[0..keep_len]);

        const next_cat = shader_plugins.discover(self.io, self.gpa, self.environ, &.{}) catch {
            self.setStatus("Shader reload failed", 2.5);
            return;
        };
        self.unloadActive();
        self.catalog.deinit();
        self.catalog = next_cat;
        self.setNone();

        const target_id = if (keep_len == 0) "none" else keep_id[0..keep_len];
        if (self.select(target_id, false)) {
            var msg_buf: [128]u8 = undefined;
            const msg = std.fmt.bufPrint(&msg_buf, "Reloaded shaders ({d} packs): {s}", .{
                self.catalog.plugins.len,
                self.activeName(),
            }) catch "Reloaded shaders";
            self.setStatus(msg, 2.5);
        }
    }

    fn ensureTarget(self: *Pipeline, idx: usize, width: i32, height: i32, filter: shader_plugins.FilterMode) !rl.RenderTexture2D {
        const w = @max(1, width);
        const h = @max(1, height);
        if (self.target_valid[idx]) {
            const cur = self.targets[idx];
            if (cur.texture.width == w and cur.texture.height == h) {
                rl.setTextureFilter(cur.texture, toRlFilter(filter));
                return cur;
            }
            rl.unloadRenderTexture(cur);
            self.target_valid[idx] = false;
            self.prepass_primed = false;
        }
        const rt = try rl.loadRenderTexture(w, h);
        rl.setTextureFilter(rt.texture, toRlFilter(filter));
        rl.setTextureWrap(rt.texture, .clamp);
        self.targets[idx] = rt;
        self.target_valid[idx] = true;
        return rt;
    }

    fn ensureHistorySlot(self: *Pipeline, slot: usize, width: i32, height: i32) !rl.RenderTexture2D {
        const w = @max(1, width);
        const h = @max(1, height);
        if (self.history_rt[slot]) |rt| {
            if (rt.texture.width == w and rt.texture.height == h) return rt;
            rl.unloadRenderTexture(rt);
            self.history_rt[slot] = null;
            self.history_count = 0;
        }
        const rt = try rl.loadRenderTexture(w, h);
        rl.setTextureFilter(rt.texture, .bilinear);
        rl.setTextureWrap(rt.texture, .clamp);
        self.history_rt[slot] = rt;
        return rt;
    }

    fn historyTextures(self: *const Pipeline) struct { prev1: ?rl.Texture2D, prev2: ?rl.Texture2D } {
        const prev1: ?rl.Texture2D = if (self.history_count >= 1)
            (if (self.history_rt[self.history_head]) |rt| rt.texture else null)
        else
            null;
        const older_slot: usize = 1 - @as(usize, self.history_head);
        const prev2: ?rl.Texture2D = if (self.history_count >= 2)
            (if (self.history_rt[older_slot]) |rt| rt.texture else prev1)
        else
            prev1;
        return .{ .prev1 = prev1, .prev2 = prev2 };
    }

    fn applyUniforms(self: *const Pipeline, pass: *const CompiledPass, params: PresentParams, out_w: f32, out_h: f32, render_w: f32, render_h: f32, prev_tex: ?rl.Texture2D, prev_tex2: ?rl.Texture2D) void {
        const src_size = [2]f32{ @abs(params.source_rect.width), @abs(params.source_rect.height) };
        const log_size = [2]f32{ params.logical_w, params.logical_h };
        const out_size = [2]f32{ out_w, out_h };
        const ren_size = [2]f32{ render_w, render_h };

        if (pass.locs.source_size >= 0) rl.setShaderValue(pass.shader, pass.locs.source_size, &src_size, .vec2);
        if (pass.locs.logical_size >= 0) rl.setShaderValue(pass.shader, pass.locs.logical_size, &log_size, .vec2);
        if (pass.locs.output_size >= 0) rl.setShaderValue(pass.shader, pass.locs.output_size, &out_size, .vec2);
        if (pass.locs.render_size >= 0) rl.setShaderValue(pass.shader, pass.locs.render_size, &ren_size, .vec2);
        if (pass.locs.time >= 0) rl.setShaderValue(pass.shader, pass.locs.time, &params.time_seconds, .float);
        if (pass.locs.frame >= 0) rl.setShaderValue(pass.shader, pass.locs.frame, &params.frame_index, .int);
        if (pass.locs.subframe >= 0) rl.setShaderValue(pass.shader, pass.locs.subframe, &params.subframe_index, .int);
        if (pass.locs.subframe_count >= 0) rl.setShaderValue(pass.shader, pass.locs.subframe_count, &params.subframe_count, .int);

        for (pass.params[0..pass.param_len]) |bp| {
            if (bp.param_idx < self.param_control_len) {
                const val = self.param_controls[bp.param_idx].value;
                rl.setShaderValue(pass.shader, bp.loc, &val, .float);
            }
        }
        if (pass.locs.original >= 0) {
            rl.setShaderValueTexture(pass.shader, pass.locs.original, params.source_tex);
        }
        if (pass.locs.prev_frame >= 0) {
            rl.setShaderValueTexture(pass.shader, pass.locs.prev_frame, prev_tex orelse params.source_tex);
        }
        if (pass.locs.prev_frame2 >= 0) {
            rl.setShaderValueTexture(pass.shader, pass.locs.prev_frame2, prev_tex2 orelse prev_tex orelse params.source_tex);
        }
        for (pass.extra_textures[0..pass.extra_tex_len]) |bt| {
            rl.setShaderValueTexture(pass.shader, bt.loc, bt.texture);
        }
    }

    /// Execute any intermediate pre-passes (`0 .. N-2`) BEFORE `rl.beginDrawing()`.
    /// On 120/240 Hz sub-frames where `source_dirty` is false, cached `.source` / `.half`
    /// results are reused automatically so multi-pass glow/bloom runs at 60 Hz instead of 240 Hz.
    pub fn preparePasses(self: *Pipeline, params: PresentParams) void {
        if (self.pass_len <= 1) return;

        const src_w: i32 = @intFromFloat(@abs(params.source_rect.width));
        const src_h: i32 = @intFromFloat(@abs(params.source_rect.height));
        const dst_w: i32 = @intFromFloat(@max(1.0, params.dest_rect.width));
        const dst_h: i32 = @intFromFloat(@max(1.0, params.dest_rect.height));

        // Ensure targets exist; if any target resized, force a fresh prepass run.
        for (0..self.pass_len - 1) |i| {
            const next_filter = self.passes[i + 1].filter;
            const dims = switch (self.passes[i].scale) {
                .source => .{ src_w, src_h },
                .half => .{ @max(1, @divTrunc(dst_w, 2)), @max(1, @divTrunc(dst_h, 2)) },
                .viewport => .{ dst_w, dst_h },
            };
            _ = self.ensureTarget(i, dims[0], dims[1], next_filter) catch return;
        }

        if (!params.source_dirty and self.prepass_primed) return;

        rl.setTextureFilter(params.source_tex, toRlFilter(self.passes[0].filter));
        rl.setTextureWrap(params.source_tex, .clamp);

        var cur_tex = params.source_tex;
        var cur_src = params.source_rect;
        const hist = self.historyTextures();

        for (0..self.pass_len - 1) |i| {
            const pass = &self.passes[i];
            const rt = self.targets[i];
            const tw: f32 = @floatFromInt(rt.texture.width);
            const th: f32 = @floatFromInt(rt.texture.height);
            rl.setTextureFilter(cur_tex, toRlFilter(pass.filter));

            rl.beginTextureMode(rt);
            rl.clearBackground(.black);
            rl.beginShaderMode(pass.shader);
            self.applyUniforms(pass, params, tw, th, tw, th, hist.prev1, hist.prev2);
            rl.drawTexturePro(
                cur_tex,
                cur_src,
                .{ .x = 0, .y = 0, .width = tw, .height = th },
                .{ .x = 0, .y = 0 },
                0,
                .white,
            );
            rl.endShaderMode();
            rl.endTextureMode();

            cur_tex = rt.texture;
            cur_src = .{ .x = 0, .y = 0, .width = tw, .height = -th };
        }
        self.prepass_primed = true;
    }

    /// Capture current unshaded canvas into trailing history ring after a 60 Hz tick if the
    /// active shader requests `u_prev_frame` or `u_prev_frame2`. Must be called outside `beginDrawing()`.
    pub fn recordPreviousFrame(self: *Pipeline, params: PresentParams) void {
        if (!self.needs_prev_frame or !params.source_dirty) return;
        const src_w: i32 = @intFromFloat(@abs(params.source_rect.width));
        const src_h: i32 = @intFromFloat(@abs(params.source_rect.height));
        const next_head: u1 = if (self.needs_prev_frame2 and self.history_count > 0) (self.history_head ^ 1) else 0;
        const rt = self.ensureHistorySlot(next_head, src_w, src_h) catch return;
        rl.beginTextureMode(rt);
        rl.clearBackground(.black);
        rl.drawTexturePro(
            params.source_tex,
            params.source_rect,
            .{ .x = 0, .y = 0, .width = @floatFromInt(src_w), .height = @floatFromInt(src_h) },
            .{ .x = 0, .y = 0 },
            0,
            .white,
        );
        rl.endTextureMode();
        self.history_head = next_head;
        self.history_count = @min(2, self.history_count + 1);
    }

    /// Draw the final pass directly inside `rl.beginDrawing() .. rl.endDrawing()`.
    pub fn drawFinal(self: *Pipeline, params: PresentParams) void {
        if (self.pass_len == 0) {
            rl.setTextureFilter(params.source_tex, .point);
            rl.drawTexturePro(params.source_tex, params.source_rect, params.dest_rect, .{ .x = 0, .y = 0 }, 0, params.tint);
            return;
        }

        const last_idx = self.pass_len - 1;
        const last_pass = &self.passes[last_idx];
        const in_tex: rl.Texture2D = if (last_idx == 0)
            params.source_tex
        else if (self.target_valid[last_idx - 1])
            self.targets[last_idx - 1].texture
        else
            params.source_tex;

        const in_src: rl.Rectangle = if (last_idx == 0 or !self.target_valid[last_idx - 1])
            params.source_rect
        else
            .{
                .x = 0,
                .y = 0,
                .width = @floatFromInt(in_tex.width),
                .height = -@as(f32, @floatFromInt(in_tex.height)),
            };

        rl.setTextureFilter(params.source_tex, toRlFilter(self.passes[0].filter));
        rl.setTextureWrap(params.source_tex, .clamp);
        rl.setTextureFilter(in_tex, toRlFilter(last_pass.filter));
        rl.setTextureWrap(in_tex, .clamp);

        const hist = self.historyTextures();
        const ren_w = params.dest_rect.width * @max(1.0, params.render_scale_x);
        const ren_h = params.dest_rect.height * @max(1.0, params.render_scale_y);

        rl.beginShaderMode(last_pass.shader);
        self.applyUniforms(last_pass, params, params.dest_rect.width, params.dest_rect.height, ren_w, ren_h, hist.prev1, hist.prev2);
        rl.drawTexturePro(in_tex, in_src, params.dest_rect, .{ .x = 0, .y = 0 }, 0, params.tint);
        rl.endShaderMode();
    }

    pub fn toggleTuner(self: *Pipeline) void {
        if (self.tuner_open) {
            self.tuner_open = false;
            return;
        }
        if (self.param_control_len == 0) {
            self.setStatus("Active shader has no tunable parameters (F8 to pick a CRT preset).", 2.5);
            return;
        }
        self.tuner_open = true;
        if (self.tuner_row >= self.param_control_len) self.tuner_row = 0;
    }

    /// Advance the live `F10` Shader Parameter Tuner. Returns `true` when any
    /// parameter override changed (adjust or `R` reset) and should be persisted.
    pub fn stepTuner(self: *Pipeline, up: bool, down: bool, left: bool, right: bool, reset: bool, close: bool) bool {
        if (!self.tuner_open) return false;
        if (close or self.param_control_len == 0) {
            self.tuner_open = false;
            return false;
        }
        var changed = false;
        if (up) self.tuner_row = (self.tuner_row + self.param_control_len - 1) % self.param_control_len;
        if (down) self.tuner_row = (self.tuner_row + 1) % self.param_control_len;
        if (left or right) {
            const ctrl = &self.param_controls[self.tuner_row];
            const delta = if (right) ctrl.step else -ctrl.step;
            const next_val = std.math.clamp(ctrl.value + delta, ctrl.min, ctrl.max);
            if (next_val != ctrl.value) {
                ctrl.value = next_val;
                self.overrides.set(self.activeId(), ctrl.uniformSlice(), ctrl.value);
                self.prepass_primed = false;
                changed = true;
            }
        }
        if (reset) {
            for (0..self.param_control_len) |i| {
                self.param_controls[i].value = self.param_controls[i].default;
            }
            self.overrides.clearShader(self.activeId());
            self.prepass_primed = false;
            self.setStatus("Shader parameters reset to defaults.", 2.0);
            changed = true;
        }
        return changed;
    }

    pub fn drawTunerOverlay(self: *const Pipeline, screen_w: i32, top_y: i32) void {
        if (!self.tuner_open or self.param_control_len == 0) return;
        const panel_w: i32 = 340;
        const row_h: i32 = 24;
        const header_h: i32 = 36;
        const footer_h: i32 = 26;
        const panel_h: i32 = header_h + @as(i32, @intCast(self.param_control_len)) * row_h + footer_h;
        const px: i32 = @max(12, screen_w - panel_w - 14);
        const py: i32 = top_y + 12;

        rl.drawRectangle(px, py, panel_w, panel_h, .{ .r = 10, .g = 14, .b = 26, .a = 224 });
        rl.drawRectangleLines(px, py, panel_w, panel_h, .{ .r = 212, .g = 175, .b = 76, .a = 235 });

        var hdr_buf: [96]u8 = @splat(0);
        const hdr = std.fmt.bufPrint(&hdr_buf, "Shader Tuner: {s}", .{self.activeName()}) catch "Shader Tuner";
        hdr_buf[hdr.len] = 0;
        rl.drawText(hdr_buf[0..hdr.len :0], px + 10, py + 9, 15, .gold);

        for (0..self.param_control_len) |i| {
            const ctrl = &self.param_controls[i];
            const ry = py + header_h + @as(i32, @intCast(i)) * row_h;
            const selected = i == self.tuner_row;
            if (selected) {
                rl.drawRectangle(px + 6, ry - 2, panel_w - 12, row_h - 2, .{ .r = 42, .g = 62, .b = 110, .a = 180 });
            }
            var lbl_buf: [48]u8 = @splat(0);
            const lbl = std.fmt.bufPrint(&lbl_buf, "{s}{s}", .{ if (selected) "> " else "  ", ctrl.labelSlice() }) catch "";
            lbl_buf[lbl.len] = 0;
            rl.drawText(lbl_buf[0..lbl.len :0], px + 10, ry + 2, 13, if (selected) .gold else .ray_white);

            // Mini slider bar
            const bar_x = px + 184;
            const bar_w: i32 = 86;
            const span = @max(0.0001, ctrl.max - ctrl.min);
            const frac = std.math.clamp((ctrl.value - ctrl.min) / span, 0.0, 1.0);
            const fill_w: i32 = @intFromFloat(frac * @as(f32, @floatFromInt(bar_w)));
            rl.drawRectangle(bar_x, ry + 6, bar_w, 8, .{ .r = 35, .g = 42, .b = 62, .a = 255 });
            rl.drawRectangle(bar_x, ry + 6, fill_w, 8, if (selected) .gold else .sky_blue);

            var val_buf: [24]u8 = @splat(0);
            const val = std.fmt.bufPrint(&val_buf, "{d:.2}", .{ctrl.value}) catch "";
            val_buf[val.len] = 0;
            rl.drawText(val_buf[0..val.len :0], px + 278, ry + 2, 13, .sky_blue);
        }

        rl.drawText("Arrows: Tune   R: Reset   F10/Esc: Close", px + 10, py + panel_h - 20, 12, .light_gray);
    }
};
