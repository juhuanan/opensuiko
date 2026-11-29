//! Isolated qualification build until the shared compiler entry point is ready.
const std = @import("std");

pub fn build(b: *std.Build) void {
    const tests = b.step("test", "Run the spell resource and setup analysis unit tests");
    for ([_][]const u8{ "src/compiler/spell_resources.zig", "src/compiler/spell_bindings.zig" }) |path| {
        const unit = b.addTest(.{ .root_module = b.createModule(.{
            .root_source_file = b.path(path),
            .target = b.graph.host,
        }) });
        tests.dependOn(&b.addRunArtifact(unit).step);
    }

    const probe = b.addExecutable(.{
        .name = "spell-resource-probe",
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/compiler/spell_resource_probe.zig"),
            .target = b.graph.host,
        }),
    });
    const run = b.addRunArtifact(probe);
    run.addPassthruArgs();
    b.step("probe", "Print the spell resource parity projection").dependOn(&run.step);
}
