//! Canonical party-content loader shared by the launcher and headless tests.
const std = @import("std");
const party_session = @import("party_session");
const zon = @import("zon_load");
pub const schema = party_session.catalogue;
const BindingDocument = struct {
    catalogue_sha256: []const u8,
    source: schema.OwnershipBindings,
};

pub const Diagnostic = struct {
    path: []const u8 = "",
    message: []const u8 = "",
};

pub const Content = struct {
    catalog: zon.Parsed(schema.Catalogue),
    bindings: zon.Parsed(schema.OwnershipBindings),

    pub fn deinit(self: *Content) void {
        self.catalog.deinit();
        self.bindings.deinit();
    }
};

/// Load the party catalogue and ownership bindings. Canonical starts require
/// both files; prototype packages may omit them and keep room-entry joins off.
pub fn load(allocator: std.mem.Allocator, io: std.Io, directory: std.Io.Dir, required: bool, diagnostic: *Diagnostic) !?Content {
    diagnostic.* = .{};
    const catalog_bytes = directory.readFileAlloc(io, "party/catalogue.zon", allocator, .limited(1024 * 1024)) catch |err| {
        diagnostic.path = "party/catalogue.zon";
        diagnostic.message = @errorName(err);
        if (err != error.FileNotFound) return err;
        if (required) return error.MissingPartyCatalogue;
        std.log.info("party catalogue is absent; room-entry joins are disabled", .{});
        return null;
    };
    defer allocator.free(catalog_bytes);
    const binding_bytes = directory.readFileAlloc(io, "party/ownership_bindings.zon", allocator, .limited(64 * 1024)) catch |err| {
        diagnostic.path = "party/ownership_bindings.zon";
        diagnostic.message = @errorName(err);
        return if (err == error.FileNotFound) error.MissingPartyBindings else err;
    };
    defer allocator.free(binding_bytes);
    const catalog = parseCatalogue(allocator, catalog_bytes) catch |err| {
        diagnostic.path = "party/catalogue.zon";
        diagnostic.message = @errorName(err);
        return err;
    };
    errdefer catalog.deinit();
    const bindings = parseBindings(allocator, binding_bytes, catalog_bytes) catch |err| {
        diagnostic.path = "party/ownership_bindings.zon";
        diagnostic.message = @errorName(err);
        return err;
    };
    return .{ .catalog = catalog, .bindings = bindings };
}

fn parseCatalogue(allocator: std.mem.Allocator, bytes: []const u8) !zon.Parsed(schema.Catalogue) {
    const parsed = try zon.parseFromSlice(schema.Catalogue, allocator, bytes, .{});
    errdefer parsed.deinit();
    try schema.validateCatalogue(parsed.value);
    return parsed;
}

fn parseBindings(allocator: std.mem.Allocator, bytes: []const u8, catalogue_bytes: []const u8) !zon.Parsed(schema.OwnershipBindings) {
    const parsed = try zon.parseFromSlice(BindingDocument, allocator, bytes, .{});
    errdefer parsed.deinit();
    const digest = try zon.sha256HexAlloc(allocator, catalogue_bytes);
    defer allocator.free(digest);
    if (!std.mem.eql(u8, digest, parsed.value.catalogue_sha256)) return error.PartyCatalogueDigestMismatch;
    try schema.validateBindings(parsed.value.source);
    return .{ .arena = parsed.arena, .value = parsed.value.source };
}

/// Lower source-pinned party witnesses at package construction. Check the
/// original hashes before encoding, then bind the two generated ZON documents.
pub fn emit(allocator: std.mem.Allocator, io: std.Io, output: std.Io.Dir, catalogue_bytes: []const u8, binding_bytes: []const u8) !void {
    const catalogue = try schema.decode(allocator, catalogue_bytes);
    defer catalogue.deinit();
    const bindings = try schema.decodeBindings(allocator, binding_bytes, catalogue_bytes);
    defer bindings.deinit();
    return emitNative(allocator, io, output, catalogue.value, bindings.value);
}

pub fn emitNative(allocator: std.mem.Allocator, io: std.Io, output: std.Io.Dir, catalogue: schema.Catalogue, bindings: schema.OwnershipBindings) !void {
    try schema.validateCatalogue(catalogue);
    try schema.validateBindings(bindings);
    const native = try zon.stringifyAlloc(allocator, catalogue);
    defer allocator.free(native);
    const digest = try zon.sha256HexAlloc(allocator, native);
    defer allocator.free(digest);
    const native_bindings = try zon.stringifyAlloc(allocator, BindingDocument{ .catalogue_sha256 = digest, .source = bindings });
    defer allocator.free(native_bindings);
    try output.writeFile(io, .{ .sub_path = "catalogue.zon", .data = native });
    try output.writeFile(io, .{ .sub_path = "ownership_bindings.zon", .data = native_bindings });
}
