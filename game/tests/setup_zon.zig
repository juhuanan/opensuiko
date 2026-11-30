//! Typed conversion and independent reference parity for embedded setup data.
const std = @import("std");
const combat = @import("combat_systems");
const events = @import("field_events");
const assets = @import("combat_systems_data");
const field_assets = @import("field_events_data");
const zon = @import("zon_load");
const battle = @import("battle_systems");
const battle_assets = @import("battle_systems_data");
const package_host = @import("package_host");
const manifest = @import("journey_manifest");

const inputs = .{
    .{ events.QueueData, "field_party_queue.zon", field_assets.queues_json },
    .{ combat.poses.Packet, "combat_systems/pose_families.zon", assets.pose_families.json },
    .{ combat.menu.vocabulary.Packet, "combat_systems/menu_lists.zon", assets.menu_lists.json },
    .{ combat.audio.plan.Content, "combat_systems/audio_integration.zon", assets.audio_integration.json },
    .{ combat.streams.Asset, "combat_systems/streams.zon", assets.streams.json },
    .{ combat.effects.Packet, "combat_systems/effect_composition.zon", assets.effect_composition.effect_composition_json },
    .{ combat.dialogue.model.Pipeline, "combat_systems/pipeline.zon", assets.pipeline.json },
    .{ combat.camera.Packet, "combat_systems/camera_model.zon", combat.camera.camera_json },
};

const battle_rules_inputs = .{
    .{ battle.spells.rules.Rules, "battle_systems/spell_rules.zon", battle.spells.asset.json },
    .{ battle.unite.catalogue.RawPacket, "battle_systems/unite_catalogue.zon", battle.unite.data.unite_catalogue_json },
    .{ battle.outcomes.Asset, "battle_systems/outcomes.zon", battle_assets.outcomes.json },
};

fn parseReference(comptime T: type, a: std.mem.Allocator, bytes: []const u8) !std.json.Parsed(T) {
    return std.json.parseFromSlice(T, a, bytes, .{ .ignore_unknown_fields = true });
}

pub fn main(init: std.process.Init) !void {
    const a = init.gpa;
    const args = try init.minimal.args.toSlice(init.arena.allocator());
    if (args.len != 2) return error.ExpectedOutputDirectory;
    var out = try std.Io.Dir.cwd().openDir(init.io, args[1], .{});
    defer out.close(init.io);
    inline for (inputs ++ battle_rules_inputs) |input| {
        const T, const name, const bytes = input;
        const reference = try parseReference(T, a, bytes);
        defer reference.deinit();
        const encoded = try zon.stringifyAlloc(a, reference.value);
        defer a.free(encoded);
        if (std.fs.path.dirname(name)) |dir| try out.createDirPath(init.io, dir);
        try out.writeFile(init.io, .{ .sub_path = name, .data = encoded });
    }
}

test "native field and battle setup packets match their JSON references" {
    const native = .{
        field_assets.queues_zon,
        assets.pose_families.zon,
        assets.menu_lists.zon,
        assets.audio_integration.zon,
        assets.streams.zon,
        assets.effect_composition.zon,
        assets.pipeline.zon,
        combat.camera.camera_zon,
        battle_assets.spell_rules.zon,
        battle_assets.unite.unite_catalogue_zon,
        battle_assets.outcomes.zon,
    };
    const a = std.testing.allocator;
    inline for (inputs ++ battle_rules_inputs, native) |input, bytes| {
        const T, _, const source = input;
        const reference = try parseReference(T, a, source);
        defer reference.deinit();
        const parsed = try zon.parseFromSlice(T, a, bytes, .{});
        defer parsed.deinit();
        try std.testing.expectEqualDeep(reference.value, parsed.value);
    }
    const digest = try zon.sha256HexAlloc(a, assets.pipeline.json);
    defer a.free(digest);
    try std.testing.expectEqualStrings(assets.pipeline.source_sha256, digest);
}

test "battle hosts admit the embedded native setup" {
    const a = std.testing.allocator;
    const presentation = try combat.Host.init(a);
    defer presentation.deinit();
    const rules = try battle.Host.init(a);
    defer rules.deinit();
}

test "native Journey manifest verifies hashes, rejects duplicates and closes the file set" {
    const a = std.testing.allocator;
    const io = std.testing.io;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const root = try tmp.dir.realPathFileAlloc(io, ".", a);
    defer a.free(root);
    const contents = ".{ .hello = \"world\" }\n";
    var hash: [32]u8 = undefined;
    std.crypto.hash.sha2.Sha256.hash(contents, &hash, .{});
    const digest = std.fmt.bytesToHex(hash, .lower);
    const file: manifest.File = .{ .path = "room.zon", .sha256 = digest };
    const doc: manifest.Document = .{ .schema = manifest.Document.version, .status = "candidate", .files = &.{file} };
    const bytes = try zon.stringifyAlloc(a, doc);
    defer a.free(bytes);
    try tmp.dir.writeFile(io, .{ .sub_path = manifest.filename, .data = bytes });
    try tmp.dir.writeFile(io, .{ .sub_path = file.path, .data = contents });
    var diagnostic = package_host.host.Diagnostic.init(a);
    defer diagnostic.deinit();
    try std.testing.expectEqual(.journey_manifest, try package_host.host.verifyPackage(a, io, root, true, &diagnostic));

    try tmp.dir.writeFile(io, .{ .sub_path = "unlisted.zon", .data = contents });
    try std.testing.expectError(error.PackageRejected, package_host.host.verifyPackage(a, io, root, true, &diagnostic));
    try std.testing.expectEqual(.resource_unlisted, diagnostic.code);
    try tmp.dir.deleteFile(io, "unlisted.zon");
    try tmp.dir.writeFile(io, .{ .sub_path = file.path, .data = "tampered" });
    try std.testing.expectError(error.PackageRejected, package_host.host.verifyPackage(a, io, root, true, &diagnostic));
    try std.testing.expectEqual(.resource_hash_mismatch, diagnostic.code);

    var duplicate = doc;
    duplicate.files = &.{ file, file };
    const bad = try zon.stringifyAlloc(a, duplicate);
    defer a.free(bad);
    try tmp.dir.writeFile(io, .{ .sub_path = manifest.filename, .data = bad });
    try std.testing.expectError(error.PackageRejected, package_host.host.verifyPackage(a, io, root, false, &diagnostic));
    try std.testing.expectEqual(.manifest_malformed, diagnostic.code);
}
