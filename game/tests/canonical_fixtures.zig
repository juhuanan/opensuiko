//! Runtime loader for disc-compiled canonical ZON package files used by tests.
//! Resolves `kit/work/build/canonical/<subpath>` (whether cwd is repo root or `game/`)
//! and caches raw bytes in `std.heap.page_allocator` for the test process lifetime.
const std = @import("std");

const Entry = struct {
    subpath: []const u8,
    bytes: []const u8,
};

var cache: std.ArrayListUnmanaged(Entry) = .empty;

/// Read a file from the compiled canonical ZON package (`kit/work/build/canonical/`).
/// Returned slice is cached for the lifetime of the test process and must not be freed.
pub fn read(subpath: []const u8) ![]const u8 {
    for (cache.items) |entry| {
        if (std.mem.eql(u8, entry.subpath, subpath)) return entry.bytes;
    }

    const alloc = std.heap.page_allocator;
    const io = std.testing.io;
    const candidates = [_][]const u8{
        try std.fmt.allocPrint(alloc, "kit/work/build/canonical/{s}", .{subpath}),
        try std.fmt.allocPrint(alloc, "../kit/work/build/canonical/{s}", .{subpath}),
    };
    defer for (candidates) |p| alloc.free(p);

    for (candidates) |path| {
        const bytes = std.Io.Dir.cwd().readFileAlloc(io, path, alloc, .limited(64 * 1024 * 1024)) catch |err| switch (err) {
            error.FileNotFound => continue,
            else => return err,
        };
        const owned_key = try alloc.dupe(u8, subpath);
        try cache.append(alloc, .{ .subpath = owned_key, .bytes = bytes });
        return bytes;
    }

    std.debug.print(
        "Missing canonical package file '{s}'. Run 'make canonical-assets' with your PS1 disc first.\n",
        .{subpath},
    );
    return error.CanonicalPackageNotBuilt;
}

/// Read a local optional research/witness fixture from `game/tests/fixtures/<subpath>`.
/// Cached for the lifetime of the test process. Returns `error.SkipZigTest` when absent
/// (e.g., on a clean clone without legacy Python-generated witness dumps).
pub fn readOptionalFixture(subpath: []const u8) ![]const u8 {
    const State = struct {
        var optional_cache: std.ArrayListUnmanaged(Entry) = .empty;
    };
    for (State.optional_cache.items) |entry| {
        if (std.mem.eql(u8, entry.subpath, subpath)) return entry.bytes;
    }

    const alloc = std.heap.page_allocator;
    const io = std.testing.io;
    const candidates = [_][]const u8{
        try std.fmt.allocPrint(alloc, "game/tests/fixtures/{s}", .{subpath}),
        try std.fmt.allocPrint(alloc, "tests/fixtures/{s}", .{subpath}),
    };
    defer for (candidates) |p| alloc.free(p);

    for (candidates) |path| {
        const bytes = std.Io.Dir.cwd().readFileAlloc(io, path, alloc, .limited(64 * 1024 * 1024)) catch |err| switch (err) {
            error.FileNotFound => continue,
            else => return err,
        };
        const owned_key = try alloc.dupe(u8, subpath);
        try State.optional_cache.append(alloc, .{ .subpath = owned_key, .bytes = bytes });
        return bytes;
    }
    return error.SkipZigTest;
}

/// Read an optional research reference file from `kit/data/reports/game_reference/<subpath>`.
/// Cached for the lifetime of the test process. Returns `error.SkipZigTest` when absent.
pub fn readOptionalGameReference(subpath: []const u8) ![]const u8 {
    const State = struct {
        var ref_cache: std.ArrayListUnmanaged(Entry) = .empty;
    };
    for (State.ref_cache.items) |entry| {
        if (std.mem.eql(u8, entry.subpath, subpath)) return entry.bytes;
    }

    const alloc = std.heap.page_allocator;
    const io = std.testing.io;
    const candidates = [_][]const u8{
        try std.fmt.allocPrint(alloc, "kit/data/reports/game_reference/{s}", .{subpath}),
        try std.fmt.allocPrint(alloc, "../kit/data/reports/game_reference/{s}", .{subpath}),
    };
    defer for (candidates) |p| alloc.free(p);

    for (candidates) |path| {
        const bytes = std.Io.Dir.cwd().readFileAlloc(io, path, alloc, .limited(64 * 1024 * 1024)) catch |err| switch (err) {
            error.FileNotFound => continue,
            else => return err,
        };
        const owned_key = try alloc.dupe(u8, subpath);
        try State.ref_cache.append(alloc, .{ .subpath = owned_key, .bytes = bytes });
        return bytes;
    }
    return error.SkipZigTest;
}

/// Replace a single-version schema string in a legacy test fixture buffer (cached).
pub fn withSchema(raw: []const u8, comptime old: []const u8, comptime new: []const u8) ![]const u8 {
    const State = struct {
        var cached: ?[]const u8 = null;
    };
    if (State.cached == null) {
        State.cached = try std.mem.replaceOwned(u8, std.heap.page_allocator, raw, old, new);
    }
    return State.cached.?;
}

/// Normalize any legacy `"<prefix><digits>"` schema string in a test fixture
/// to `"<prefix><current>"` once in `page_allocator`.
pub fn normalizeSchemaPrefix(raw: []const u8, comptime prefix: []const u8, comptime current: []const u8) ![]const u8 {
    const needle = "\"" ++ prefix;
    const alloc = std.heap.page_allocator;
    var out: std.ArrayListUnmanaged(u8) = .empty;
    var cursor: usize = 0;
    while (std.mem.indexOfPos(u8, raw, cursor, needle)) |start| {
        const digits_start = start + needle.len;
        var digits_end = digits_start;
        while (digits_end < raw.len and std.ascii.isDigit(raw[digits_end])) : (digits_end += 1) {}
        if (digits_end > digits_start and digits_end < raw.len and raw[digits_end] == '"') {
            try out.appendSlice(alloc, raw[cursor..start]);
            try out.appendSlice(alloc, "\"" ++ prefix ++ current ++ "\"");
            cursor = digits_end + 1;
        } else {
            try out.appendSlice(alloc, raw[cursor..digits_start]);
            cursor = digits_start;
        }
    }
    if (cursor == 0) return raw;
    try out.appendSlice(alloc, raw[cursor..]);
    return out.toOwnedSlice(alloc);
}

pub fn ownershipBindingsSource() ![]const u8 {
    const State = struct {
        var cached: ?[]const u8 = null;
    };
    if (State.cached == null) {
        const raw = try read("party/ownership_bindings.zon");
        const marker = ".source = ";
        const start = (std.mem.indexOf(u8, raw, marker) orelse return error.InvalidBindings) + marker.len;
        const end = std.mem.lastIndexOf(u8, raw, " }") orelse return error.InvalidBindings;
        const alloc = std.heap.page_allocator;
        State.cached = try std.mem.concat(alloc, u8, &.{ raw[start..end], raw[end + 2 ..] });
    }
    return State.cached.?;
}

pub fn episodeRoom() ![]const u8 {
    return withSchema(try readOptionalFixture("journey_room.zon"), "\"suikoden-room/7\"", "\"suikoden-room/18\"");
}

pub fn episodeBattle() ![]const u8 {
    const State = struct {
        var cached: ?[]const u8 = null;
    };
    if (State.cached == null) {
        State.cached = try normalizeSchemaPrefix(try readOptionalFixture("journey_battle.zon"), "suikoden-battle-trial/", "46");
    }
    return State.cached.?;
}

pub fn episodeJourney() ![]const u8 {
    const State = struct {
        var cached: ?[]const u8 = null;
    };
    if (State.cached == null) {
        const a = std.heap.page_allocator;
        const step1 = try std.mem.replaceOwned(u8, a, try readOptionalFixture("journey.zon"), "\"suikoden-journey/2\"", "\"suikoden-journey/3\"");
        defer a.free(step1);
        State.cached = try std.mem.replaceOwned(u8, a, step1, "\"battle/trial.json\"", "\"battle/trial.zon\"");
    }
    return State.cached.?;
}
