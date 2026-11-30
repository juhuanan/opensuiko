//! Embedded by build.zig alongside a native package's binary pool and ZON
//! index. The package supplies only data, including the bounds of each span.
const raw = @embedFile("resources.bin");
const Span = struct { start: usize, end: usize };
const Row = struct { id: []const u8, kind: []const u8, data: Span, palette: ?Span };
const rows: []const Row = @import("resources.zon");

pub const Entry = struct { id: []const u8, kind: []const u8, data: []const u8, palette: ?[]const u8 };
pub const entries = blk: {
    @setEvalBranchQuota(100_000);
    var result: [rows.len]Entry = undefined;
    for (rows, &result) |row, *entry| {
        entry.* = .{
            .id = row.id,
            .kind = row.kind,
            .data = raw[row.data.start..row.data.end],
            .palette = if (row.palette) |span| raw[span.start..span.end] else null,
        };
    }
    break :blk result;
};
