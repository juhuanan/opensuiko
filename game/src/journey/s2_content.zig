//! Suikoden II media validation, provenance verification, and optional campaign packet loaders.
const std = @import("std");
const zon_load = @import("zon_load");
const journey = @import("journey");
const roster_sources = @import("s2_roster");
const route_graph = @import("s2_campaign_graph");
const s2_catalogue = @import("s2_item_catalogue");
const content = @import("journey_content.zig");

const Diagnostic = content.Diagnostic;
const LoadOptions = content.LoadOptions;
const ArtifactFormat = content.ArtifactFormat;

pub const s2_opening_movie_path = "video/s2-opening-source.zon";
pub const s2_startup_logo_path = "startup_logo.zon";
pub const s2_logo_plane_path = "startup_logo.psx15";
pub const s2_logo_width = 320;
pub const s2_logo_height = 240;
pub const s2_logo_plane_bytes = s2_logo_width * s2_logo_height * 2;

pub fn checkS2OpeningMovie(allocator: std.mem.Allocator, io: std.Io, directory: std.Io.Dir, diagnostic: *Diagnostic) !void {
    return checkS2OpeningMovieWithOptions(allocator, io, directory, diagnostic, .{});
}

pub fn checkS2OpeningMovieWithOptions(allocator: std.mem.Allocator, io: std.Io, directory: std.Io.Dir, diagnostic: *Diagnostic, options: LoadOptions) !void {
    const Manifest = struct {
        schema: []const u8,
        selector: u8,
        lba: u32,
        raw_sectors: u32,
        raw_sha256: []const u8,
        native_stop_marker: u32,
        codec_frames: u32,
        fps: u16,
        width: u16,
        height: u16,
        sample_rate_hz: u32,
        pcm_sample_frames: u32,
        video_path: []const u8,
        video_sha256: []const u8,
        audio_path: []const u8,
        audio_sha256: []const u8,
    };
    const path = s2_opening_movie_path;
    const bytes = try content.read(allocator, io, directory, path, 4096, diagnostic);
    defer allocator.free(bytes);
    const manifest = zon_load.parseFromSlice(Manifest, allocator, bytes, .{}) catch |err| return diagnostic.record(path, err);
    defer manifest.deinit();
    const v = manifest.value;
    if (!std.mem.eql(u8, v.schema, "suikoden2-opening-movie/1") or
        (!options.allow_modified and (v.selector != 10 or v.lba != 179959 or
            v.raw_sectors != 23820 or !std.mem.eql(u8, v.raw_sha256, "14dfd9e0d418179d66c65b6401155126a339c392ecb5d5b841f22a078a820aaa") or
            v.native_stop_marker != 2377 or v.codec_frames != 2382 or v.fps != 15 or v.width != 320 or v.height != 224 or
            v.sample_rate_hz != 37800 or v.pcm_sample_frames != 5965344)))
        return diagnostic.record(path, error.InvalidMovieManifest);
    inline for (.{
        .{ "video/s2-opening.sjv", v.video_path, v.video_sha256 },
        .{ "video/s2-opening.wav", v.audio_path, v.audio_sha256 },
    }) |resource| {
        const expected_path, const declared_path, const expected_hash = resource;
        if (!std.mem.eql(u8, expected_path, declared_path)) return diagnostic.record(path, error.InvalidMoviePath);
        if (!options.allow_modified) {
            const actual = @import("journey_manifest").hashFile(directory, io, expected_path) catch |err| return diagnostic.record(expected_path, err);
            if (!std.mem.eql(u8, &actual, expected_hash)) return diagnostic.record(expected_path, error.MovieHashMismatch);
        } else {
            directory.access(io, expected_path, .{}) catch |err| return diagnostic.record(expected_path, err);
        }
    }
}

pub fn checkS2StartupLogo(allocator: std.mem.Allocator, io: std.Io, directory: std.Io.Dir, diagnostic: *Diagnostic) !void {
    return checkS2StartupLogoWithOptions(allocator, io, directory, diagnostic, .{});
}

pub fn checkS2StartupLogoWithOptions(allocator: std.mem.Allocator, io: std.Io, directory: std.Io.Dir, diagnostic: *Diagnostic, options: LoadOptions) !void {
    const Manifest = struct {
        schema: []const u8,
        width: u16,
        height: u16,
        plane_path: []const u8,
        plane_sha256: []const u8,
    };
    const path = s2_startup_logo_path;
    const bytes = try content.read(allocator, io, directory, path, 4096, diagnostic);
    defer allocator.free(bytes);
    const manifest = zon_load.parseFromSlice(Manifest, allocator, bytes, .{}) catch |err| return diagnostic.record(path, err);
    defer manifest.deinit();
    const v = manifest.value;
    if (!std.mem.eql(u8, v.schema, "suikoden2-startup-logo/1") or v.width != s2_logo_width or v.height != s2_logo_height or
        !std.mem.eql(u8, v.plane_path, s2_logo_plane_path))
        return diagnostic.record(path, error.InvalidS2StartupLogoManifest);
    const file = directory.openFile(io, s2_logo_plane_path, .{}) catch |err| return diagnostic.record(s2_logo_plane_path, err);
    defer file.close(io);
    const len = file.length(io) catch |err| return diagnostic.record(s2_logo_plane_path, err);
    if (len != s2_logo_plane_bytes) return diagnostic.record(s2_logo_plane_path, error.InvalidS2StartupLogoPlane);
    if (!options.allow_modified) {
        const actual = @import("journey_manifest").hashFile(directory, io, s2_logo_plane_path) catch |err| return diagnostic.record(s2_logo_plane_path, err);
        if (!std.mem.eql(u8, &actual, v.plane_sha256)) return diagnostic.record(s2_logo_plane_path, error.S2StartupLogoHashMismatch);
    }
}

fn expand5(v: u5) u8 {
    const n: u8 = v;
    return (n << 3) | (n >> 2);
}

pub fn loadS2StartupLogoRgba(allocator: std.mem.Allocator, io: std.Io, directory: std.Io.Dir) ![]u8 {
    const plane = try directory.readFileAlloc(io, s2_logo_plane_path, allocator, .limited(s2_logo_plane_bytes + 1));
    defer allocator.free(plane);
    if (plane.len != s2_logo_plane_bytes) return error.InvalidS2StartupLogoPlane;
    const out = try allocator.alloc(u8, s2_logo_width * s2_logo_height * 4);
    for (0..s2_logo_width * s2_logo_height) |i| {
        const word = std.mem.readInt(u16, plane[2 * i ..][0..2], .little);
        out[4 * i ..][0..4].* = .{ expand5(@truncate(word)), expand5(@truncate(word >> 5)), expand5(@truncate(word >> 10)), 255 };
    }
    return out;
}

const S2StartOrigin = struct {
    schema: []const u8 = "",
    release: []const u8 = "",
    start_origin: ?enum { retail_new_game, selected_area_preview } = null,
    new_game_zon_sha256: []const u8 = "",
    journey_zon_sha256: []const u8 = "",
};

pub fn matchesRetailTitleOrigin(allocator: std.mem.Allocator, provenance: []const u8, journey_bytes: []const u8, seed_sha: ?[]const u8) !bool {
    const expected_seed = seed_sha orelse return false;
    if (expected_seed.len != 64) return false;
    const row = zon_load.parseFromSlice(S2StartOrigin, allocator, provenance, .{ .ignore_unknown_fields = true }) catch |err| switch (err) {
        error.OutOfMemory => return err,
        else => return false,
    };
    defer row.deinit();
    const value = row.value;
    if (!std.mem.eql(u8, value.schema, "suikoden2-campaign-package/1") or
        !std.mem.eql(u8, value.release, "north_america_1_0") or
        value.start_origin != .retail_new_game or
        !std.mem.eql(u8, value.new_game_zon_sha256, expected_seed)) return false;
    var digest: [32]u8 = undefined;
    std.crypto.hash.sha2.Sha256.hash(journey_bytes, &digest, .{});
    const hex = std.fmt.bytesToHex(digest, .lower);
    return std.mem.eql(u8, value.journey_zon_sha256, &hex);
}

pub const S2OriginEvidence = struct {
    retail: bool = false,
    regional_items: bool = false,
    war_stamp: ?journey.war.s2.Hash = null,
    duel_stamp: ?[]const u8 = null,
    item_stamp: ?[]const u8 = null,
    merchant_stamp: ?[64]u8 = null,
    roster_stamp: ?[64]u8 = null,
    route_stamp: ?[64]u8 = null,
    initial_party_stamp: ?[64]u8 = null,
};

fn matchesAnyRegionalS2Origin(allocator: std.mem.Allocator, provenance: []const u8, journey_bytes: []const u8, seed_sha: ?[]const u8) !bool {
    const expected_seed = seed_sha orelse return false;
    if (expected_seed.len != 64) return false;
    const row = zon_load.parseFromSlice(S2StartOrigin, allocator, provenance, .{ .ignore_unknown_fields = true }) catch |err| switch (err) {
        error.OutOfMemory => return err,
        else => return false,
    };
    defer row.deinit();
    const value = row.value;
    if (!std.mem.eql(u8, value.schema, "suikoden2-campaign-package/1") or
        std.mem.eql(u8, value.release, "north_america_1_0") or
        value.release.len == 0 or
        value.start_origin != .retail_new_game or
        !std.mem.eql(u8, value.new_game_zon_sha256, expected_seed)) return false;
    var digest: [32]u8 = undefined;
    std.crypto.hash.sha2.Sha256.hash(journey_bytes, &digest, .{});
    const hex = std.fmt.bytesToHex(digest, .lower);
    return std.mem.eql(u8, value.journey_zon_sha256, &hex);
}

pub fn readS2Origin(
    allocator: std.mem.Allocator,
    content_allocator: std.mem.Allocator,
    io: std.Io,
    directory: std.Io.Dir,
    journey_bytes: []const u8,
    seed_sha: ?[]const u8,
    diagnostic: *Diagnostic,
    allow_modified: bool,
) !S2OriginEvidence {
    const path = "s2_provenance.zon";
    const bytes = content.readRaw(allocator, io, directory, path, 32 * 1024) catch |err| switch (err) {
        error.OutOfMemory => return err,
        else => return .{},
    };
    defer allocator.free(bytes);
    const Claim = struct { war_deployment_sha256: ?[]const u8 = null, duel_programs_sha256: ?[]const u8 = null, item_catalogue_sha256: ?[]const u8 = null, merchant_calls_sha256: ?[]const u8 = null, roster_sources_sha256: ?[]const u8 = null, route_graph_sha256: ?[]const u8 = null, initial_party_sha256: ?[]const u8 = null };
    const origin_matches_modified = if (allow_modified) blk: {
        const row = zon_load.parseFromSlice(S2StartOrigin, allocator, bytes, .{ .ignore_unknown_fields = true }) catch |err| switch (err) {
            error.OutOfMemory => return err,
            else => break :blk false,
        };
        defer row.deinit();
        break :blk std.mem.eql(u8, row.value.schema, "suikoden2-campaign-package/1") and row.value.start_origin == .retail_new_game;
    } else false;
    if (origin_matches_modified or !try matchesRetailTitleOrigin(allocator, bytes, journey_bytes, seed_sha)) {
        if (origin_matches_modified or try matchesAnyRegionalS2Origin(allocator, bytes, journey_bytes, seed_sha)) {
            const claim = zon_load.parseWire(Claim, allocator, bytes, .{ .ignore_unknown_fields = true }) catch |err| return diagnostic.record(path, err);
            defer claim.deinit();
            var reg_out = S2OriginEvidence{ .retail = origin_matches_modified, .regional_items = true };
            if (claim.value.item_catalogue_sha256) |stamp| {
                if (stamp.len == 64) reg_out.item_stamp = try content_allocator.dupe(u8, stamp);
            }
            if (claim.value.war_deployment_sha256) |stamp| {
                if (stamp.len == 64) {
                    var h: journey.war.s2.Hash = undefined;
                    @memcpy(&h, stamp[0..64]);
                    reg_out.war_stamp = h;
                }
            }
            if (claim.value.duel_programs_sha256) |stamp| {
                if (stamp.len == 64) reg_out.duel_stamp = try content_allocator.dupe(u8, stamp);
            }
            if (claim.value.route_graph_sha256) |stamp| {
                if (stamp.len == 64) reg_out.route_stamp = route_graph.claim(stamp) catch null;
            }
            if (claim.value.merchant_calls_sha256) |stamp| {
                if (reg_out.item_stamp != null and stamp.len == 64) {
                    var raw: [32]u8 = undefined;
                    if (std.fmt.hexToBytes(&raw, stamp)) |_| {
                        reg_out.merchant_stamp = std.fmt.bytesToHex(raw, .lower);
                    } else |_| {}
                }
            }
            if (claim.value.roster_sources_sha256) |stamp| {
                if (stamp.len == 64) reg_out.roster_stamp = roster_sources.claim(stamp) catch null;
            }
            if (claim.value.initial_party_sha256) |stamp| {
                if (reg_out.item_stamp != null and reg_out.roster_stamp != null and stamp.len == 64) {
                    reg_out.initial_party_stamp = roster_sources.claim(stamp) catch null;
                }
            }
            return reg_out;
        }
        return .{};
    }
    // Only a matching retail package can opt in. A well-formed legacy
    // receipt has no field, not a claim that its placeholder is a scenario.
    const claim = zon_load.parseWire(Claim, allocator, bytes, .{ .ignore_unknown_fields = true }) catch |err| return diagnostic.record(path, err);
    defer claim.deinit();
    var out = S2OriginEvidence{ .retail = true };
    if (claim.value.war_deployment_sha256) |stamp| {
        const original = journey.war.s2.north_america_v1_deployment;
        if (!std.mem.eql(u8, stamp, &original)) return diagnostic.record(path, error.S2WarProvenanceMismatch);
        out.war_stamp = original;
    }
    if (claim.value.duel_programs_sha256) |stamp| {
        if (!std.mem.eql(u8, stamp, journey.duel.s2.retail_content)) return diagnostic.record(path, error.S2DuelProvenanceMismatch);
        out.duel_stamp = journey.duel.s2.retail_content;
    }
    if (claim.value.item_catalogue_sha256) |stamp| {
        if (!std.mem.eql(u8, stamp, s2_catalogue.retail_stamp)) return diagnostic.record(path, error.S2ItemProvenanceMismatch);
        out.item_stamp = s2_catalogue.retail_stamp;
    }
    if (claim.value.initial_party_sha256) |stamp| {
        if (claim.value.item_catalogue_sha256 == null or claim.value.roster_sources_sha256 == null) return diagnostic.record(path, error.S2InitialPartyMissingCatalogues);
        out.initial_party_stamp = roster_sources.claim(stamp) catch |err| return diagnostic.record(path, err);
    }
    if (claim.value.route_graph_sha256) |stamp| out.route_stamp = route_graph.claim(stamp) catch |err| return diagnostic.record(path, err);
    if (claim.value.roster_sources_sha256) |stamp| out.roster_stamp = roster_sources.claim(stamp) catch |err| return diagnostic.record(path, err);
    if (claim.value.merchant_calls_sha256) |stamp| {
        if (out.item_stamp == null) return diagnostic.record(path, error.S2MerchantsRequireNativeItems);
        if (stamp.len != 64) return diagnostic.record(path, error.InvalidS2MerchantHash);
        var raw: [32]u8 = undefined;
        _ = std.fmt.hexToBytes(&raw, stamp) catch return diagnostic.record(path, error.InvalidS2MerchantHash);
        const canonical = std.fmt.bytesToHex(raw, .lower);
        if (!std.mem.eql(u8, stamp, &canonical)) return diagnostic.record(path, error.InvalidS2MerchantHash);
        out.merchant_stamp = canonical;
    }
    return out;
}

pub fn readS2ProgramDisc(
    backing: std.mem.Allocator,
    io: std.Io,
    directory: std.Io.Dir,
    diagnostic: *Diagnostic,
    comptime format: ArtifactFormat,
    mismatch: anyerror,
    allow_regional: bool,
) ![64]u8 {
    // An explicit release binding must still match the independent physical
    // disc claim, not merely a list of special-mode IDs in journey.zon.
    const disc = try content.readArtifact(backing, io, directory, "disc-source", 4096, diagnostic, format);
    defer backing.free(disc.bytes);
    const Source = struct { schema: []const u8, release: []const u8, boot_path: []const u8, boot_sha256: []const u8 };
    const source = zon_load.parseWire(Source, backing, disc.bytes, .{ .ignore_unknown_fields = true }) catch |err| return diagnostic.record(disc.path, err);
    defer source.deinit();
    if (!std.mem.eql(u8, source.value.schema, "suikoden2-disc-source/1") or source.value.boot_sha256.len != 64)
        return diagnostic.record(disc.path, mismatch);
    if (!allow_regional and (!std.mem.eql(u8, source.value.release, "north_america_1_0") or !std.mem.eql(u8, source.value.boot_path, "SLUS_009.58")))
        return diagnostic.record(disc.path, mismatch);
    if (allow_regional and (source.value.release.len == 0 or source.value.boot_path.len == 0))
        return diagnostic.record(disc.path, mismatch);
    var binary_hash: [32]u8 = undefined;
    _ = std.fmt.hexToBytes(&binary_hash, source.value.boot_sha256) catch return diagnostic.record(disc.path, mismatch);
    const hash = std.fmt.bytesToHex(binary_hash, .lower);
    if (!std.mem.eql(u8, source.value.boot_sha256, &hash)) return diagnostic.record(disc.path, mismatch);
    return hash;
}

pub fn loadS2WarPlans(
    backing: std.mem.Allocator,
    arena: std.mem.Allocator,
    io: std.Io,
    directory: std.Io.Dir,
    diagnostic: *Diagnostic,
    comptime format: ArtifactFormat,
    stamp: journey.war.s2.Hash,
    executable: [64]u8,
    regional: bool,
    allow_modified: bool,
) !*const journey.war.s2.Packet {
    const resource = try content.readArtifact(backing, io, directory, "war/scenarios", 256 * 1024, diagnostic, format);
    defer backing.free(resource.bytes);
    // arena owns every nested allocation of the retained packet.
    const parsed = (if (allow_modified) journey.war.loadScenariosModified(arena, resource.bytes) else if (regional) journey.war.loadScenariosRegional(arena, resource.bytes, stamp) else journey.war.loadScenarios(arena, resource.bytes, stamp)) catch |err| return diagnostic.record(resource.path, err);
    const verified = switch (parsed) {
        .s2 => |p| p.value,
        .s1 => return diagnostic.record(resource.path, error.UnexpectedWarScenarioSchema),
    };
    if (!allow_modified and !std.mem.eql(u8, &executable, &verified.executable_sha256))
        return diagnostic.record("disc-source.zon", error.S2WarDiscSourceMismatch);
    const retain = try arena.create(journey.war.s2.Packet);
    retain.* = verified;
    return retain;
}

pub fn loadS2DuelPrograms(
    backing: std.mem.Allocator,
    arena: std.mem.Allocator,
    io: std.Io,
    directory: std.Io.Dir,
    diagnostic: *Diagnostic,
    comptime format: ArtifactFormat,
    stamp: []const u8,
    executable: [64]u8,
    regional: bool,
    allow_modified: bool,
) !*const journey.duel.s2.Packet {
    const resource = try content.readArtifact(backing, io, directory, "duel/duels", journey.duel.s2.max_bytes, diagnostic, format);
    defer backing.free(resource.bytes);
    const p = journey.duel.loadPrograms(arena, resource.bytes, .{ .s2 = .{
        .origin = .retail_new_game,
        .executable_sha256 = &executable,
        .expected_sha256 = stamp,
        .regional = regional,
        .allow_modified = allow_modified,
    } }) catch |err| {
        if (err == error.S2DuelDiscSourceMismatch) return diagnostic.record("disc-source.zon", err);
        return diagnostic.record(resource.path, err);
    };
    const retain = try arena.create(journey.duel.s2.Packet);
    retain.* = switch (p) {
        .s2 => |data| data.value,
        .s1 => return diagnostic.record(resource.path, error.WrongDuelPackageKind),
    };
    return retain;
}

pub fn loadS2ItemCatalogue(
    backing: std.mem.Allocator,
    arena: std.mem.Allocator,
    io: std.Io,
    directory: std.Io.Dir,
    diagnostic: *Diagnostic,
    comptime format: ArtifactFormat,
    stamp: []const u8,
    executable: [64]u8,
    regional: bool,
    allow_modified: bool,
) !*const s2_catalogue.Packet {
    const file = try content.readArtifact(backing, io, directory, "services/s2_item_catalogue", s2_catalogue.max_bytes, diagnostic, format);
    defer backing.free(file.bytes);
    const p = (if (allow_modified) s2_catalogue.loadModified(arena, file.bytes) else if (regional) s2_catalogue.loadRegional(arena, file.bytes, &executable, stamp) else s2_catalogue.load(arena, file.bytes, &executable, stamp)) catch |err| {
        if (err == error.S2ItemDiscSourceMismatch) return diagnostic.record("disc-source.zon", err);
        return diagnostic.record(file.path, err);
    };
    const out = try arena.create(s2_catalogue.Packet);
    out.* = p.value;
    return out;
}
