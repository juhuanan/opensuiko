const std = @import("std");
const rl = @import("raylib");
const boot = @import("journey_boot");
const frame = @import("journey_frame");
const journey_content = @import("journey_content");
const persistence = @import("journey_persistence");
const psp_package = @import("psp_package");
const saturn_package = @import("saturn_package");
const war_mode = @import("war_mode");

/// Shared content readers also serve historical tooling. The player only reads ZON.
pub const native_content_only = true;

pub fn main(init: std.process.Init) !void {
    const args = try init.minimal.args.toSlice(init.arena.allocator());
    if ((args.len == 2 or args.len == 3) and std.mem.eql(u8, args[1], "--war-check")) {
        try war_mode.check(init, if (args.len == 3) args[2] else null);
        return;
    }
    if ((args.len >= 2 and args.len <= 4) and std.mem.eql(u8, args[1], "--war")) {
        try war_mode.run(init, if (args.len >= 3) args[2] else null, if (args.len == 4) args[3] else null);
        return;
    }
    if (args.len == 3 and std.mem.eql(u8, args[1], "--check-content")) {
        const has_playable_room = blk: {
            var probe = std.Io.Dir.cwd().openDir(init.io, args[2], .{}) catch break :blk false;
            defer probe.close(init.io);
            probe.access(init.io, "room.zon", .{}) catch break :blk false;
            break :blk true;
        };
        if (!has_playable_room and saturn_package.isSaturnPack(init.io, init.gpa, args[2])) {
            var dir = std.Io.Dir.cwd().openDir(init.io, args[2], .{}) catch |err| {
                std.debug.print("ERROR: {s}: {s}\n", .{ args[2], @errorName(err) });
                std.process.exit(1);
            };
            defer dir.close(init.io);
            var sdiag: saturn_package.Diagnostic = .{};
            var pkg = saturn_package.Package.load(init.gpa, init.io, dir, true, &sdiag) catch |err| {
                std.debug.print("ERROR: {s}: {s}\n", .{ sdiag.path, @errorName(err) });
                std.process.exit(1);
            };
            defer pkg.deinit();
            const booted = pkg.bootNewGame() catch |err| {
                std.debug.print("ERROR: saturn boot: {s}\n", .{@errorName(err)});
                std.process.exit(1);
            };
            std.debug.print("OK: {s} is a loadable Sega Saturn content package ({d} characters, {d} items, {d} duels, {d} war scenarios, {d} field sub-areas / {d} rooms, hero={s} Lv{d})\n", .{
                args[2],
                pkg.roster.templates.len,
                pkg.items.len,
                booted.available_duels,
                booted.available_war_scenarios,
                pkg.field_index.sub_areas.len,
                pkg.field_index.total_rooms,
                booted.hero_name,
                booted.hero_level,
            });
            return;
        }
        if (!has_playable_room and psp_package.isPspPack(init.io, init.gpa, args[2])) {
            var dir = std.Io.Dir.cwd().openDir(init.io, args[2], .{}) catch |err| {
                std.debug.print("ERROR: {s}: {s}\n", .{ args[2], @errorName(err) });
                std.process.exit(1);
            };
            defer dir.close(init.io);
            var pdiag: psp_package.Diagnostic = .{};
            var pkg = psp_package.Package.load(init.gpa, init.io, dir, true, &pdiag) catch |err| {
                std.debug.print("ERROR: {s}: {s}\n", .{ pdiag.path, @errorName(err) });
                std.process.exit(1);
            };
            defer pkg.deinit();
            const booted = pkg.bootNewGame() catch |err| {
                std.debug.print("ERROR: psp boot: {s}\n", .{@errorName(err)});
                std.process.exit(1);
            };
            std.debug.print("OK: {s} is a loadable PSP content package ({s} v{s}, {d}x{d} widescreen, {d}-way move, {d} overlays, {d} chars, {d} items, {d} runes, {d} event rooms, {d} rendered rooms, {d} BGM, {d} SFX, {d} gallery snapshots)\n", .{
                args[2],
                booted.disc_id,
                booted.disc_version,
                pkg.header.viewport.width,
                pkg.header.viewport.height,
                booted.movement_directions,
                booted.overlays_verified,
                booted.character_slots,
                booted.item_count,
                booted.rune_count,
                booted.event_room_count,
                booted.rendered_room_count,
                booted.bgm_track_count,
                booted.sfx_wav_count,
                booted.gallery_snapshots,
            });
            return;
        }
        var diagnostic: journey_content.Diagnostic = .{};
        var checked = boot.load(init, args[1..3], true, &diagnostic) catch |err| {
            if (diagnostic.cause != null) std.debug.print("ERROR: {s}: {s}\n", .{ diagnostic.path, @errorName(err) }) else std.debug.print("ERROR: {s}\n", .{@errorName(err)});
            std.process.exit(1);
        };
        defer checked.deinit();
        validateStrikeReactions(&checked.bundle) catch std.process.exit(1);
        frame.checkFieldAtlas(init.gpa, &checked) catch |err| {
            std.debug.print("ERROR: atlas.png: {s}\n", .{@errorName(err)});
            std.process.exit(1);
        };
        frame.checkSceneryAtlases(init.gpa, &checked) catch std.process.exit(1);
        frame.checkDiceAtlas(init.gpa, &checked) catch |err| {
            std.debug.print("ERROR: dice/faces.png: {s}\n", .{@errorName(err)});
            std.process.exit(1);
        };
        frame.checkDuelAtlas(init.gpa, &checked) catch |err| {
            std.debug.print("ERROR: duel/atlas.png: {s}\n", .{@errorName(err)});
            std.process.exit(1);
        };
        frame.checkCrossingAtlas(init.gpa, &checked) catch |err| {
            std.debug.print("ERROR: travel/crossing.png: {s}\n", .{@errorName(err)});
            std.process.exit(1);
        };
        frame.checkBattleImages(init.gpa, checked.path, checked.bundle.combat) catch std.process.exit(1);
        frame.checkBattlefieldAtlas(init.gpa, checked.path, checked.bundle.combat) catch |err| {
            std.debug.print("ERROR: battle/ground.png: {s}\n", .{@errorName(err)});
            std.process.exit(1);
        };
        frame.checkSpellAtlas(init.gpa, &checked) catch |err| {
            std.debug.print("ERROR: battle/spell_effects.png: {s}\n", .{@errorName(err)});
            std.process.exit(1);
        };
        std.debug.print("OK: {s} is a loadable content package\n", .{args[2]});
        return;
    }
    if ((args.len == 3 or args.len == 4) and std.mem.eql(u8, args[1], "--check-persistence")) {
        if (init.environ_map.get("SUIKODEN_USER_DATA") == null) return error.PersistenceRequiresUserDataOverride;
        const phase = std.meta.stringToEnum(persistence.CheckPhase, args[2]) orelse return error.InvalidArguments;
        var diagnostic: journey_content.Diagnostic = .{};
        var checked = try boot.load(init, args[2..], false, &diagnostic);
        defer checked.deinit();
        defer checked.state.releaseRestoredSave();
        try persistence.check(init, checked.save_path.?, &checked.state, phase);
        return;
    }
    if (args.len > 1 and std.mem.startsWith(u8, args[1], "--")) {
        std.log.err("Invalid headless command or missing argument", .{});
        return error.InvalidArguments;
    }
    var diagnostic: journey_content.Diagnostic = .{};
    run(init, args, &diagnostic) catch |err| {
        if (diagnostic.cause != null) {
            std.log.err("Content/startup ({s}): {s}", .{ diagnostic.path, @errorName(err) });
        } else std.log.err("Content/startup: {s}", .{@errorName(err)});
        if (err == error.WindowInitializationFailed or err == error.InvalidArguments) return err;
        try frame.showStartupError(err, diagnostic.path, diagnostic.cause);
        std.process.exit(1);
    };
}

fn validateStrikeReactions(bundle: *const journey_content.Bundle) !void {
    var missing_knockout = false;
    for (bundle.combat.enemies) |enemy| {
        if (!bundle.missingStrikeKnockout(enemy.id)) continue;
        std.debug.print("ERROR: battle/spells.zon: MissingCounterKnockout for enemy '{s}'\n", .{enemy.id});
        missing_knockout = true;
    }
    if (missing_knockout) return error.MissingCounterKnockout;
}

fn run(init: std.process.Init, args: []const [:0]const u8, diagnostic: *journey_content.Diagnostic) !void {
    const boot_state = try init.gpa.create(boot.Boot);
    defer init.gpa.destroy(boot_state);
    try boot.loadInto(boot_state, init, args, false, diagnostic);
    defer boot_state.deinit();
    validateStrikeReactions(&boot_state.bundle) catch |err| {
        diagnostic.* = .{ .path = "battle/spells.zon", .cause = err };
        return err;
    };
    try frame.run(init, boot_state);
}
