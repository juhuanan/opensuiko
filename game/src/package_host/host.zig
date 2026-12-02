//! Package host glue.
//!
//! This file bridges the package_host modules to the shared owners.  It adds no
//! second loader, save owner, input filter or scheduler: each helper calls the
//! underlying module and returns its typed value or error to the owner that
//! already performs the operation.
//!
//! * `resolveContent`   -- standalone resource discovery (no source-tree path).
//! * `verifyPackage`    -- closed manifest/hash/schema validation, used only
//!                         when the root carries its package manifest.
//! * `stateDirectory`   -- validated per-user override for canonical startup.
//! * `slotInfos`        -- slot snapshot adapter over `save_slots.Summary`.
//! * `tabletPortrait`   -- FACE resource join over the tablet view.
//! * `warehouseEntry`   -- AZUKARI admission, deliberately unreachable from
//!                         ordinary play (the NPC conversation is undecoded).

const std = @import("std");
const zon_load = @import("zon_load");
const entry_mod = @import("entry/root.zig");
const discovery_mod = @import("discovery/root.zig");
const bundle_mod = @import("bundle/root.zig");
const frontiers_mod = @import("frontiers/root.zig");
const frontiers_data = @import("frontiers/table.zig");
const hq_tablet = @import("hq").tablet;
const summaries = @import("pause_menu").save_slots;

pub const Diagnostic = discovery_mod.Diagnostic;

pub const Content = struct {
    location: discovery_mod.Location,

    pub fn deinit(self: *Content) void {
        self.location.deinit();
        self.* = undefined;
    }
};

/// Resolve the content root through package discovery.  `explicit` wins; otherwise the
/// documented executable-relative / environment candidates are used.  There is
/// no repository-relative fallback.
pub fn resolveContent(
    allocator: std.mem.Allocator,
    io: std.Io,
    executable_dir: []const u8,
    explicit: ?[]const u8,
    environ: *const std.process.Environ.Map,
    diagnostic: *discovery_mod.Diagnostic,
) !Content {
    var location = try discovery_mod.discovery.contentRoot(allocator, io, .{
        .explicit = explicit,
        .environment = environ.get("SUIKODEN_CONTENT"),
        .executable_dir = executable_dir,
    }, diagnostic);
    errdefer location.deinit();
    verifyDisc(allocator, io, location.path) catch |err| {
        if (err != error.DiscSourceMismatch) return err;
        return diagnostic.fail(.provenance_invalid, "disc-source.zon", "the package and executable have different disc sources", .{}, "use the executable built for this content package");
    };
    return .{ .location = location };
}

/// The executable embeds some rules at build time. Check the receipt before
/// combining them with loose assets. Legacy builds and packages have no receipt.
pub fn verifyDisc(allocator: std.mem.Allocator, io: std.Io, root: []const u8) !void {
    var directory = try std.Io.Dir.cwd().openDir(io, root, .{});
    defer directory.close(io);
    const expected = @import("compiled_disc").source;
    const bytes = directory.readFileAlloc(io, "disc-source.zon", allocator, .limited(4096)) catch |err| switch (err) {
        error.FileNotFound => if (expected.len == 0) return else return error.DiscSourceMismatch,
        else => return err,
    };
    defer allocator.free(bytes);
    if (expected.len == 0) return error.DiscSourceMismatch;
    if (std.mem.eql(u8, bytes, expected)) return;
    if (!std.meta.eql(try discIdentity(allocator, bytes), try discIdentity(allocator, expected))) return error.DiscSourceMismatch;
}

const DiscIdentity = struct { boot: [32]u8, main: [32]u8 };

// Sector locations are provenance. A repacked disc with the same two
// executables uses the same release rules.
fn discIdentity(allocator: std.mem.Allocator, bytes: []const u8) !DiscIdentity {
    const File = struct { sha256: []const u8 };
    const Receipt = struct { schema: []const u8, boot: File, main: File };
    const parsed = @import("zon_load").parseFromSlice(Receipt, allocator, bytes, .{ .ignore_unknown_fields = true, .log_errors = false }) catch |err| switch (err) {
        error.ParseZon => return error.DiscSourceMismatch,
        else => return err,
    };
    defer parsed.deinit();
    const value = parsed.value;
    if (!std.mem.eql(u8, value.schema, "suikoden-ps1-package-source/1") or
        value.boot.sha256.len != 64 or value.main.sha256.len != 64) return error.DiscSourceMismatch;
    var result: DiscIdentity = undefined;
    _ = std.fmt.hexToBytes(&result.boot, value.boot.sha256) catch return error.DiscSourceMismatch;
    _ = std.fmt.hexToBytes(&result.main, value.main.sha256) catch return error.DiscSourceMismatch;
    return result;
}

pub const PackageKind = enum { absent, journey_manifest, validated_package };

/// Inspect the optional native manifest. Explicit content checks verify all
/// file hashes and require the directory to match the manifest.
pub fn verifyPackage(
    allocator: std.mem.Allocator,
    io: std.Io,
    root: []const u8,
    check_journey_files: bool,
    diagnostic: *discovery_mod.Diagnostic,
) !PackageKind {
    var directory = try std.Io.Dir.cwd().openDir(io, root, .{});
    defer directory.close(io);
    const native_name = @import("journey_manifest").filename;
    const file = directory.openFile(io, native_name, .{ .follow_symlinks = false, .allow_directory = false }) catch |err| switch (err) {
        error.FileNotFound => return .absent,
        error.SymLinkLoop => return diagnostic.fail(.manifest_symlink, native_name, "manifest must be a regular file", .{}, "restore the package manifest"),
        else => return err,
    };
    file.close(io);
    try discovery_mod.package.verifyNativeJourney(allocator, io, root, check_journey_files, diagnostic);
    return .journey_manifest;
}

/// Historical manifest probe; not consulted by canonical startup.
pub fn verifyLegacyPackage(
    allocator: std.mem.Allocator,
    io: std.Io,
    root: []const u8,
    check_journey_files: bool,
    diagnostic: *discovery_mod.Diagnostic,
) !PackageKind {
    const path = try std.fs.path.join(allocator, &.{ root, "manifest.json" });
    defer allocator.free(path);
    const file = std.Io.Dir.cwd().openFile(io, path, .{ .follow_symlinks = !check_journey_files, .allow_directory = false }) catch |err| switch (err) {
        error.FileNotFound => return .absent,
        error.SymLinkLoop => return diagnostic.fail(.manifest_symlink, "manifest.json", "manifest must be a regular file", .{}, "restore the package manifest"),
        else => return err,
    };
    defer file.close(io);
    var buffer: [8192]u8 = undefined;
    var reader = file.reader(io, &buffer);
    const bytes = try reader.interface.allocRemaining(allocator, .limited(256 * 1024));
    defer allocator.free(bytes);
    const Version = struct { schema: []const u8 };
    const parsed = zon_load.parseAnyWire(Version, allocator, bytes, .{ .ignore_unknown_fields = true }) catch return error.MalformedManifest;
    defer parsed.deinit();
    if (std.mem.eql(u8, parsed.value.schema, "suikoden-journey-manifest/1")) {
        if (check_journey_files) try discovery_mod.package.verifyJourneyFiles(allocator, io, root, bytes, diagnostic);
        return .journey_manifest;
    }
    if (!std.mem.eql(u8, parsed.value.schema, discovery_mod.schema)) return error.UnsupportedManifestSchema;
    var opened = try discovery_mod.open(allocator, io, root, .{}, diagnostic);
    opened.deinit();
    return .validated_package;
}

/// Resolve an explicit user-data override; otherwise the platform default applies.
pub fn stateDirectory(
    allocator: std.mem.Allocator,
    io: std.Io,
    content_root: []const u8,
    executable_dir: []const u8,
    environ: *const std.process.Environ.Map,
    diagnostic: *Diagnostic,
) !?[]u8 {
    if (environ.get("SUIKODEN_USER_DATA")) |override| {
        var user = try discovery_mod.discovery.userDataRoot(allocator, io, .{ .environment = override, .environ = environ }, diagnostic);
        errdefer user.deinit();
        try discovery_mod.discovery.validateSeparation(content_root, user.path, diagnostic);
        if (discovery_mod.discovery.macBundleRoot(executable_dir)) |bundle| {
            const real_bundle = try std.Io.Dir.cwd().realPathFileAlloc(io, bundle, allocator);
            defer allocator.free(real_bundle);
            try discovery_mod.discovery.validateSeparation(real_bundle, user.path, diagnostic);
        }
        return user.path;
    }
    return null;
}

/// Historical bundle layout probe; not consulted by canonical startup.
pub fn legacyStateDirectory(
    allocator: std.mem.Allocator,
    io: std.Io,
    content_root: []const u8,
    environ: *const std.process.Environ.Map,
) !?[]u8 {
    const parent = std.fs.path.dirname(content_root) orelse return null;
    const path = try std.fs.path.join(allocator, &.{ parent, "manifest.json" });
    defer allocator.free(path);
    const bytes = std.Io.Dir.cwd().readFileAlloc(io, path, allocator, .limited(512 * 1024)) catch |err| switch (err) {
        error.FileNotFound => return null,
        else => return err,
    };
    defer allocator.free(bytes);
    var parsed = bundle_mod.manifest.Manifest.parse(allocator, bytes) catch return null;
    defer parsed.deinit();
    parsed.value.validate(allocator) catch return null;
    const scheme = bundle_mod.state.Scheme.fromManifest(parsed.value) catch return null;
    const home = environ.get("HOME") orelse environ.get("USERPROFILE") orelse return null;
    if (!std.fs.path.isAbsolute(home)) return null;
    return try scheme.rootPath(allocator, home);
}

/// Map the existing save summaries to the entry slot snapshot.  A stored name
/// is used as stored; the prototype `Adventure N` label is not a save identity,
/// so a ready/backup slot that still carries it is reported as damaged instead
/// of being presented as a named save.
pub fn slotInfos(buffer: *[3]entry_mod.slots.SlotInfo, items: []const summaries.Summary) [3]entry_mod.slots.SlotInfo {
    for (items, 0..) |_, index| {
        const entry = &items[index];
        const default = summaries.defaultLabel(index);
        const name = entry.name.text();
        const is_default = std.mem.eql(u8, name, default.text());
        const named = !is_default and name.len != 0;
        buffer[index] = .{
            .status = switch (entry.status) {
                .empty => .empty,
                .ready => if (named) .ready else .damaged,
                .backup => if (named) .backup else .damaged,
                .damaged => .damaged,
                .future => .future,
            },
            .name = if (named) name else "",
            .scene = entry.scene,
            .level = entry.level,
            .seconds = entry.seconds,
            .order = @intCast(entry.seconds),
            .roster_total = 0,
            .party = &.{},
        };
    }
    return buffer.*;
}

/// Resolve the portrait resource for one revealed tablet row.  The reveal gate
/// belongs to `hq.tablet`; this only joins the revealed (page, cell) to the source FACE
/// page descriptor.  No pixels are decoded or cached here.
pub fn tabletPortrait(flags: [frontiers_data.tablet_entry_count]u8, tablet_entry: u8) !?frontiers_mod.FaceResource {
    const session = try frontiers_mod.tablet(flags);
    return session.portrait(tablet_entry);
}

pub const StartSeedCheck = struct {
    ok: bool,
    digest: [32]u8,
};

/// Canonical start provenance: the packaged opening bytes must hash to
/// the policy's start-seed digest before a route may be presented as canonical.
/// A mismatch is a typed refusal, not a silent prototype start.
pub fn verifyStartSeed(opening_json: []const u8) StartSeedCheck {
    var digest: [32]u8 = undefined;
    std.crypto.hash.sha2.Sha256.hash(opening_json, &digest, .{});
    return .{ .ok = std.mem.eql(u8, &digest, &entry_mod.policy.start_seed_sha256), .digest = digest };
}

pub const WarehouseAdmission = struct {
    allowed: bool = false,
    reason: []const u8 = "",
};

/// The AZUKARI warehouse join.  It is *closed* for ordinary play: the NPC
/// conversation that selects the overlay is not derived, so this helper exists
/// only for the declared/non-canonical path and reports why it refused.
pub fn warehouseAdmission(revision: u64) WarehouseAdmission {
    _ = revision;
    return .{ .allowed = false, .reason = "azukari_npc_conversation_unresolved" };
}

test "a default slot label is not accepted as a save identity" {
    var items: [3]summaries.Summary = summaries.emptySummaries();
    items[0] = .{ .status = .ready, .name = summaries.defaultLabel(0), .scene = "village", .level = 1 };
    var buffer: [3]entry_mod.slots.SlotInfo = undefined;
    const infos = slotInfos(&buffer, items);
    try std.testing.expectEqual(entry_mod.slots.Status.damaged, infos[0].status);
    try std.testing.expectEqualStrings("", infos[0].name);
}
