//! Build module/executable/test registration helper for OpenSuiko.
const std = @import("std");

pub const ModSpec = struct { []const u8, []const u8, []const []const u8 };

pub const Registry = struct {
    b: *std.Build,
    target: std.Build.ResolvedTarget,
    optimize: std.builtin.OptimizeMode,
    test_filter: ?[]const u8,
    test_file: ?[]const u8,
    test_step: *std.Build.Step,
    mods: std.StringHashMapUnmanaged(*std.Build.Module) = .{},

    pub fn addData(self: *Registry, name: []const u8, path: std.Build.LazyPath) void {
        const m = self.b.createModule(.{ .root_source_file = path });
        self.mods.put(self.b.allocator, name, m) catch @panic("OOM");
    }

    fn bind(self: *Registry, alias: []const u8, existing: []const u8) void {
        self.mods.put(self.b.allocator, alias, self.get(existing)) catch @panic("OOM");
    }

    pub fn add(self: *Registry, name: []const u8, path: []const u8, dep_names: []const []const u8) void {
        const m = self.b.addModule(name, .{
            .root_source_file = self.b.path(path),
            .target = self.target,
            .optimize = self.optimize,
            .imports = self.imports(dep_names),
        });
        self.mods.put(self.b.allocator, name, m) catch @panic("OOM");
    }

    pub fn get(self: *const Registry, name: []const u8) *std.Build.Module {
        return self.mods.get(name) orelse std.debug.panic("unknown module: {s}", .{name});
    }

    pub fn imports(self: *const Registry, names: []const []const u8) []const std.Build.Module.Import {
        const out = self.b.allocator.alloc(std.Build.Module.Import, names.len) catch @panic("OOM");
        for (names, 0..) |name, i| out[i] = .{ .name = name, .module = self.get(name) };
        return out;
    }

    pub fn addTest(
        self: *const Registry,
        step: ?*std.Build.Step,
        source_path: []const u8,
        dep_names: []const []const u8,
        cwd_parent: bool,
    ) *std.Build.Step.Compile {
        const compile = self.b.addTest(.{
            .root_module = self.b.createModule(.{
                .root_source_file = self.b.path(source_path),
                .target = self.target,
                .optimize = self.optimize,
                .imports = self.imports(dep_names),
            }),
            .filters = if (self.test_filter) |filter| &.{filter} else &.{},
        });
        const run = self.b.addRunArtifact(compile);
        run.step.name = self.b.fmt("run {s}", .{source_path});
        // Runtime packages and fixtures can change without recompiling the tests.
        run.has_side_effects = true;
        if (cwd_parent) run.setCwd(self.b.path(".."));
        if (step) |s| {
            if (s != self.test_step or self.test_file == null) s.dependOn(&run.step);
        }
        self.registerTestFile(source_path, &run.step);
        return compile;
    }

    // The ordinary suites already import these tests. Create another compilation
    // root only when a developer selects a domain directly.
    pub fn addFocusedDomains(self: *const Registry, paths: []const []const u8, deps: []const []const u8, cwd_parent: bool) ?*std.Build.Step.Compile {
        const file = self.test_file orelse return null;
        for (paths) |path| {
            if (std.mem.eql(u8, file, path)) {
                return self.addTest(null, path, deps, cwd_parent);
            }
        }
        return null;
    }

    pub fn registerTestFile(self: *const Registry, path: []const u8, run: *std.Build.Step) void {
        if (self.test_file) |file| {
            // Some compiler roots also belong to a domain suite.
            if (self.test_step.dependencies.items.len == 0 and std.mem.eql(u8, file, path)) self.test_step.dependOn(run);
        }
    }

    pub fn addRayExe(
        self: *const Registry,
        name: []const u8,
        source_path: []const u8,
        raylib: *std.Build.Dependency,
        dep_names: []const []const u8,
    ) *std.Build.Step.Compile {
        const exe = self.b.addExecutable(.{
            .name = name,
            .root_module = self.b.createModule(.{
                .root_source_file = self.b.path(source_path),
                .target = self.target,
                .optimize = self.optimize,
                .imports = self.imports(dep_names),
            }),
        });
        exe.root_module.linkLibrary(raylib.artifact("raylib"));
        return exe;
    }

    pub fn addHostExe(
        self: *const Registry,
        name: []const u8,
        source_path: []const u8,
        dep_names: []const []const u8,
    ) *std.Build.Step.Compile {
        return self.b.addExecutable(.{
            .name = name,
            .root_module = self.b.createModule(.{
                .root_source_file = self.b.path(source_path),
                .target = self.target,
                .optimize = self.optimize,
                .imports = self.imports(dep_names),
            }),
        });
    }

    pub fn addRunStep(
        self: *const Registry,
        step_name: []const u8,
        description: []const u8,
        exe: *std.Build.Step.Compile,
        first_arg: ?[]const u8,
    ) void {
        const run = self.b.addRunArtifact(exe);
        if (first_arg) |arg| run.addArg(arg);
        run.addPassthruArgs();
        self.b.step(step_name, description).dependOn(&run.step);
    }

    pub fn addHostTool(
        self: *const Registry,
        step_name: []const u8,
        description: []const u8,
        exe_name: []const u8,
        source_path: []const u8,
        dep_names: []const []const u8,
    ) *std.Build.Step.Compile {
        const exe = self.addHostExe(exe_name, source_path, dep_names);
        self.addRunStep(step_name, description, exe, null);
        return exe;
    }

    pub fn addTests(
        self: *const Registry,
        step: ?*std.Build.Step,
        paths: []const []const u8,
        dep_names: []const []const u8,
        cwd_parent: bool,
    ) void {
        for (paths) |path| _ = self.addTest(step, path, dep_names, cwd_parent);
    }
};
