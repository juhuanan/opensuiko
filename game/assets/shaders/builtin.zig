//! Embedded built-in OpenSuiko shader packs (single source of truth with `game/assets/shaders/`).

pub const EmbeddedFile = struct {
    rel_path: []const u8,
    bytes: []const u8,
};

pub const BuiltinPack = struct {
    id: []const u8,
    manifest_zon: []const u8,
    files: []const EmbeddedFile,
};

pub const packs = [_]BuiltinPack{
    .{
        .id = "sharp-bilinear",
        .manifest_zon = @embedFile("sharp-bilinear/shader.zon"),
        .files = &.{
            .{ .rel_path = "sharp_bilinear.fs", .bytes = @embedFile("sharp-bilinear/sharp_bilinear.fs") },
        },
    },
    .{
        .id = "crt-scanlines",
        .manifest_zon = @embedFile("crt-scanlines/shader.zon"),
        .files = &.{
            .{ .rel_path = "crt_scanlines.fs", .bytes = @embedFile("crt-scanlines/crt_scanlines.fs") },
        },
    },
    .{
        .id = "crt-trinitron",
        .manifest_zon = @embedFile("crt-trinitron/shader.zon"),
        .files = &.{
            .{ .rel_path = "crt_trinitron.fs", .bytes = @embedFile("crt-trinitron/crt_trinitron.fs") },
        },
    },
    .{
        .id = "crt-glow",
        .manifest_zon = @embedFile("crt-glow/shader.zon"),
        .files = &.{
            .{ .rel_path = "bloom_extract.fs", .bytes = @embedFile("crt-glow/bloom_extract.fs") },
            .{ .rel_path = "crt_glow_final.fs", .bytes = @embedFile("crt-glow/crt_glow_final.fs") },
        },
    },
    .{
        .id = "crt-beam",
        .manifest_zon = @embedFile("crt-beam/shader.zon"),
        .files = &.{
            .{ .rel_path = "crt_beam.fs", .bytes = @embedFile("crt-beam/crt_beam.fs") },
        },
    },
    .{
        .id = "crt-lottes",
        .manifest_zon = @embedFile("crt-lottes/shader.zon"),
        .files = &.{
            .{ .rel_path = "crt_lottes.fs", .bytes = @embedFile("crt-lottes/crt_lottes.fs") },
        },
    },
    .{
        .id = "crt-hyllian",
        .manifest_zon = @embedFile("crt-hyllian/shader.zon"),
        .files = &.{
            .{ .rel_path = "crt_hyllian.fs", .bytes = @embedFile("crt-hyllian/crt_hyllian.fs") },
        },
    },
    .{
        .id = "crt-blurbusters",
        .manifest_zon = @embedFile("crt-blurbusters/shader.zon"),
        .files = &.{
            .{ .rel_path = "crt_blurbusters.fs", .bytes = @embedFile("crt-blurbusters/crt_blurbusters.fs") },
        },
    },
};
