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
const hq = @import("hq");
const hq_assets = @import("hq_data");

const references = @import("reference_fixtures");

const inputs = .{
    .{ events.QueueData, "field_party_queue.zon", references.field_party_queue },
    .{ combat.poses.Packet, "combat_systems/pose_families.zon", references.pose_families },
    .{ combat.menu.vocabulary.Packet, "combat_systems/menu_lists.zon", references.menu_lists },
    .{ combat.audio.plan.Content, "combat_systems/audio_integration.zon", references.audio_integration },
    .{ combat.streams.Asset, "combat_systems/streams.zon", references.streams },
    .{ combat.effects.Packet, "combat_systems/effect_composition.zon", references.effect_composition },
    .{ combat.dialogue.model.Pipeline, "combat_systems/pipeline.zon", references.pipeline },
    .{ combat.camera.Packet, "src/combat_systems/camera/camera_model.zon", combat.camera.camera_json },
};

const battle_rules_inputs = .{
    .{ battle.spells.rules.Rules, "battle_systems/spell_rules.zon", references.spell_rules },
    .{ battle.unite.catalogue.RawPacket, "battle_systems/unite_catalogue.zon", references.unite_catalogue },
    .{ battle.outcomes.Asset, "battle_systems/outcomes.zon", references.outcomes },
};

const hq_inputs = .{
    .{ hq.scene.Catalogue, "hq/stages.zon", references.hq_stages },
    .{ hq.windows.Asset, "hq/recruitment_windows.zon", references.hq_windows },
    .{ hq.roster.source.Packet, "hq/roster.zon", references.hq_roster },
    .{ hq.services.Packet, "hq/service_callers.zon", references.hq_services },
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
    inline for (inputs ++ battle_rules_inputs ++ hq_inputs) |input| {
        const T, const name, const bytes = input;
        const reference = try parseReference(T, a, bytes);
        defer reference.deinit();
        const encoded = try zon.stringifyAlloc(a, reference.value);
        defer a.free(encoded);
        if (std.fs.path.dirname(name)) |dir| try out.createDirPath(init.io, dir);
        try out.writeFile(init.io, .{ .sub_path = name, .data = encoded });
    }
}

test "native HQ packets match their typed source witnesses and preserve content identity" {
    const a = std.testing.allocator;
    const native = .{ hq_assets.stages.zon, hq_assets.recruitment_windows.zon, hq_assets.roster.zon, hq_assets.service_callers.zon };
    inline for (hq_inputs, native) |input, bytes| {
        const T, _, const source = input;
        const reference = try parseReference(T, a, source);
        defer reference.deinit();
        const parsed = try zon.parseFromSlice(T, a, bytes, .{});
        defer parsed.deinit();
        try std.testing.expectEqualDeep(reference.value, parsed.value);
    }
    var raw_digest: [32]u8 = undefined;
    std.crypto.hash.sha2.Sha256.hash(references.hq_windows, &raw_digest, .{});
    const windows_sha256 = std.fmt.bytesToHex(raw_digest, .lower);
    try std.testing.expectEqualStrings(hq_assets.recruitment_windows.asset_sha256, &windows_sha256);
    var identity = std.crypto.hash.sha2.Sha256.init(.{});
    identity.update("suikoden-hq-content/1");
    for ([_][]const u8{ references.hq_stage_plan, references.hq_stages, references.hq_windows, references.hq_roster, references.hq_services, references.hq_tablet }) |source| {
        var digest: [32]u8 = undefined;
        std.crypto.hash.sha2.Sha256.hash(source, &digest, .{});
        identity.update(&digest);
    }
    var digest: [32]u8 = undefined;
    identity.final(&digest);
    try std.testing.expectEqualStrings(hq_assets.content_sha256, &std.fmt.bytesToHex(digest, .lower));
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
    const digest = try zon.sha256HexAlloc(a, references.pipeline);
    defer a.free(digest);
    try std.testing.expectEqualStrings(assets.pipeline.source_sha256, digest);
}

test "battle hosts admit the embedded native setup" {
    const a = std.testing.allocator;
    const presentation = try @import("combat_systems/fixtures.zig").Fixture.init(a);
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
    var diagnostic = package_host.Diagnostic.init(a);
    defer diagnostic.deinit();
    try std.testing.expectEqual(.journey_manifest, try package_host.verifyPackage(a, io, root, true, &diagnostic));

    try tmp.dir.writeFile(io, .{ .sub_path = "unlisted.zon", .data = contents });
    try std.testing.expectError(error.PackageRejected, package_host.verifyPackage(a, io, root, true, &diagnostic));
    try std.testing.expectEqual(.resource_unlisted, diagnostic.code);
    try tmp.dir.deleteFile(io, "unlisted.zon");
    try tmp.dir.writeFile(io, .{ .sub_path = file.path, .data = "tampered" });
    try std.testing.expectError(error.PackageRejected, package_host.verifyPackage(a, io, root, true, &diagnostic));
    try std.testing.expectEqual(.resource_hash_mismatch, diagnostic.code);

    var duplicate = doc;
    duplicate.files = &.{ file, file };
    const bad = try zon.stringifyAlloc(a, duplicate);
    defer a.free(bad);
    try tmp.dir.writeFile(io, .{ .sub_path = manifest.filename, .data = bad });
    try std.testing.expectError(error.PackageRejected, package_host.verifyPackage(a, io, root, false, &diagnostic));
    try std.testing.expectEqual(.manifest_malformed, diagnostic.code);
}

test "field scene contexts, dialogue, graphics and actor rosters preserve their typed records" {
    const a = std.testing.allocator;
    inline for (.{
        .{ events.Context, field_assets.context, "vb6_field_context" },
        .{ events.Context, field_assets.vaa_context, "vaa_field_context" },
        .{ events.Context, field_assets.village_dialogue_context, "vb6_room0_dialogue_context" },
        .{ events.Context, field_assets.village_exit_context, "vb6_room0_world_exit_context" },
        .{ events.DialogueData, field_assets.dialogue, "field_dialogue" },
        .{ events.DialogueData, field_assets.vaa_dialogue, "vaa_field_dialogue" },
        .{ events.DialogueData, field_assets.village_dialogue, "field_dialogue_vb6_room0" },
        .{ events.DialogueData, field_assets.village_exit_dialogue, "field_dialogue_vb6_room0_world_exit" },
        .{ events.GraphicsData, field_assets.graphics, "field_party_graphics" },
        .{ events.ordinary.Packet, field_assets.ordinary, "field_ordinary_actors" },
        .{ events.ordinary.Packet, field_assets.village_actors, "field_ordinary_actors_vb6_room0" },
        .{ events.ordinary.Packet, field_assets.village_dialogue_actors, "field_ordinary_actors_vb6_room0_dialogue" },
    }) |input| {
        const T, const bytes, const name = input;
        const reference = try parseReference(T, a, references.fieldPacket(name));
        defer reference.deinit();
        const parsed = try zon.parseFromSlice(T, a, bytes, .{});
        defer parsed.deinit();
        try std.testing.expectEqualDeep(reference.value, parsed.value);
    }
}
