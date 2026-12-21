//! Standalone pure-Zig 1998 Windows Suikoden PC asset compiler CLI.
//! Mirrors `saturn_main.zig` (`suikoden-saturn-compiler`).
const std = @import("std");
const pc_area_dll = @import("pc_area_dll.zig");
const pc_avi = @import("pc_avi.zig");
const pc_dat = @import("pc_dat.zig");
const pc_datadll = @import("pc_datadll.zig");
const pc_iso = @import("pc_iso.zig");
const pc_pack = @import("pc_pack.zig");
const pc_package = @import("pc_package.zig");
const pc_s2_journey = @import("pc_s2_journey.zig");
const pc_world_map = @import("pc_world_map.zig");
const zon = @import("compiler_shared").zon_fmt;

pub fn main(init: std.process.Init) !void {
    const arena = init.arena.allocator();
    const args = try init.minimal.args.toSlice(arena);
    if (args.len < 3) return usage();

    const cmd = args[1];
    const iso_path = args[2];

    if (std.mem.eql(u8, cmd, "inspect")) {
        return cmdInspect(init, arena, iso_path);
    }
    if (std.mem.eql(u8, cmd, "verify")) {
        return cmdVerify(init, arena, iso_path);
    }
    if (args.len < 4) return usage();
    const out_path = args[3];
    const with_movie = args.len >= 5 and std.mem.eql(u8, args[4], "--with-movie");
    try forbidAccepted(out_path);

    if (std.mem.eql(u8, cmd, "extract-portraits")) {
        return cmdExtract(init, arena, iso_path, out_path, .portraits, with_movie);
    }
    if (std.mem.eql(u8, cmd, "extract-characters")) {
        return cmdExtract(init, arena, iso_path, out_path, .characters, with_movie);
    }
    if (std.mem.eql(u8, cmd, "extract-duels")) {
        return cmdExtract(init, arena, iso_path, out_path, .duels, with_movie);
    }
    if (std.mem.eql(u8, cmd, "extract-war")) {
        return cmdExtract(init, arena, iso_path, out_path, .war, with_movie);
    }
    if (std.mem.eql(u8, cmd, "extract-battle")) {
        return cmdExtract(init, arena, iso_path, out_path, .battle, with_movie);
    }
    if (std.mem.eql(u8, cmd, "extract-minigames")) {
        return cmdExtract(init, arena, iso_path, out_path, .minigames, with_movie);
    }
    if (std.mem.eql(u8, cmd, "extract-areas")) {
        return cmdExtract(init, arena, iso_path, out_path, .areas, with_movie);
    }
    if (std.mem.eql(u8, cmd, "extract-audio")) {
        return cmdExtract(init, arena, iso_path, out_path, .audio, with_movie);
    }
    if (std.mem.eql(u8, cmd, "extract-sfx")) {
        return cmdExtract(init, arena, iso_path, out_path, .sfx, with_movie);
    }
    if (std.mem.eql(u8, cmd, "extract-movie")) {
        return cmdExtract(init, arena, iso_path, out_path, .movie, with_movie);
    }
    if (std.mem.eql(u8, cmd, "extract-maps")) {
        return cmdExtract(init, arena, iso_path, out_path, .maps, with_movie);
    }
    if (std.mem.eql(u8, cmd, "extract-tables")) {
        return cmdExtract(init, arena, iso_path, out_path, .tables, with_movie);
    }
    if (std.mem.eql(u8, cmd, "compile-package")) {
        return cmdExtract(init, arena, iso_path, out_path, .package, with_movie);
    }
    if (std.mem.eql(u8, cmd, "compile-world")) {
        return cmdExtract(init, arena, iso_path, out_path, .world, with_movie);
    }
    if (std.mem.eql(u8, cmd, "export-s2-journey")) {
        var scope: []const u8 = "opening";
        var ai: usize = 4;
        while (ai < args.len) : (ai += 1) {
            if (std.mem.eql(u8, args[ai], "--scope") and ai + 1 < args.len) {
                scope = args[ai + 1];
                ai += 1;
            }
        }
        return cmdExportS2Journey(init, iso_path, out_path, scope);
    }
    if (std.mem.eql(u8, cmd, "extract-all")) {
        return cmdExtract(init, arena, iso_path, out_path, .all, with_movie);
    }
    return usage();
}

fn usage() error{InvalidArguments} {
    std.log.err("usage: suikoden-pc-compiler <inspect|verify|extract-portraits|extract-characters|extract-duels|extract-war|extract-battle|extract-minigames|extract-areas|extract-audio|extract-sfx|extract-movie|extract-maps|extract-tables|compile-package|compile-world|extract-all|export-s2-journey> <iso|game-dir> [<out-dir>] [--with-movie|--scope opening|chapter1|all|<areas>]", .{});
    return error.InvalidArguments;
}

fn cmdExportS2Journey(init: std.process.Init, game_dir: []const u8, out_path: []const u8, scope: []const u8) !void {
    const summary = try pc_s2_journey.exportPcS2JourneyPackage(init.io, init.gpa, game_dir, out_path, scope);
    var stdout_buf: [1024]u8 = undefined;
    var stdout = std.Io.File.stdout().writer(init.io, &stdout_buf);
    try stdout.interface.print("pc-s2-journey: scope={s} areas={d} rooms={d} events={d} dialogues={d} bgm={d}\n", .{
        summary.scope,
        summary.areas_exported,
        summary.rooms_exported,
        summary.events_exported,
        summary.dialogue_lines,
        summary.bgm_tracks,
    });
    try stdout.interface.flush();
}

fn forbidAccepted(out_path: []const u8) !void {
    if (std.mem.indexOf(u8, out_path, "kit/work/accepted") != null or
        std.mem.indexOf(u8, out_path, "kit/work/assets_zig") != null)
    {
        std.log.err("refusing to write candidate PC extraction into accepted tree: {s}", .{out_path});
        return error.RefusedAcceptedOutput;
    }
}

fn cmdInspect(init: std.process.Init, arena: std.mem.Allocator, iso_path: []const u8) !void {
    var iso = try pc_iso.PcIso.open(init.io, arena, init.environ_map, iso_path);
    defer iso.close(init.io);

    var stdout_buf: [4096]u8 = undefined;
    var stdout = std.Io.File.stdout().writer(init.io, &stdout_buf);
    const w = &stdout.interface;
    try w.print("release: {t}\n", .{iso.info.release});
    try w.print("joliet: {}\n", .{iso.info.joliet});
    try w.print("iso_files: {d}\n", .{iso.info.iso_files});
    try w.print("setup1_files: {d}\n", .{iso.info.setup1_files});
    try w.print("loose_fdata: {}\n", .{iso.info.has_loose_fdata});
    try w.print("total_indexed: {d}\n", .{iso.entries.len});
    try w.print("volume_id_hex: {s}\n", .{iso.info.volume_id_hex[0..iso.info.volume_id_len]});
    try w.flush();
}

fn cmdVerify(init: std.process.Init, arena: std.mem.Allocator, iso_path: []const u8) !void {
    var iso = try pc_iso.PcIso.open(init.io, arena, init.environ_map, iso_path);
    defer iso.close(init.io);
    const counts = try pc_pack.verifyAll(init.io, arena, &iso);
    const dats = try pc_dat.verifyAll(init.io, arena, &iso);
    const tbls = try pc_datadll.verify(init.io, arena, &iso);
    const areas = try pc_area_dll.verifyAllAreas(init.io, arena, &iso);
    const wmaps = try pc_world_map.verifyAllWorldMaps(init.io, arena, &iso);

    var stdout_buf: [4096]u8 = undefined;
    var stdout = std.Io.File.stdout().writer(init.io, &stdout_buf);
    const w = &stdout.interface;
    try w.print("VERIFY OK ({t}): cbm={d} zim={d} zic={d} zac={d} (frames={d}) zdc={d} dat={d} (dungeons={d} villages={d} houses={d} rooms={d} exact_eof={d}/{d}) datadll=(items={d} weapons={d} chars={d} monsters={d} item_shops={d} armor_shops={d}) area_dlls=(matched={d} villages={d} dungeons={d} rooms={d} houses={d} npcs={d}+{d} inns={d} shops={d} story_msgs={d}) world_maps=(regions={d} locations={d})\n", .{
        iso.info.release,
        counts.cbm,
        counts.zim,
        counts.zic,
        counts.zac,
        counts.zac_frames,
        counts.zdc,
        dats.files,
        dats.dungeons,
        dats.villages,
        dats.houses,
        dats.total_rooms,
        dats.exact_eof,
        dats.files,
        tbls.items,
        tbls.weapons,
        tbls.characters,
        tbls.monsters,
        tbls.item_shops,
        tbls.armor_shops,
        areas.dlls_matched,
        areas.villages,
        areas.dungeons,
        areas.rooms,
        areas.houses,
        areas.npcs,
        areas.house_npcs,
        areas.inns,
        areas.shops,
        areas.story_messages,
        wmaps.regions,
        wmaps.locations,
    });
    try w.flush();
}

const Mode = enum { portraits, characters, duels, war, battle, minigames, areas, audio, sfx, movie, maps, tables, package, world, all };

fn cmdExtract(init: std.process.Init, arena: std.mem.Allocator, iso_path: []const u8, out_path: []const u8, mode: Mode, with_movie: bool) !void {
    var iso = try pc_iso.PcIso.open(init.io, arena, init.environ_map, iso_path);
    defer iso.close(init.io);

    try std.Io.Dir.cwd().createDirPath(init.io, out_path);
    var out_dir = try std.Io.Dir.cwd().openDir(init.io, out_path, .{});
    defer out_dir.close(init.io);

    var stdout_buf: [4096]u8 = undefined;
    var stdout = std.Io.File.stdout().writer(init.io, &stdout_buf);
    const w = &stdout.interface;

    switch (mode) {
        .portraits => {
            const n = try pc_pack.exportPortraits(init.io, arena, &iso, out_dir);
            try w.print("Exported {d} PC portraits (64x64) + contact_sheet.png + portraits.zon to {s}\n", .{ n, out_path });
        },
        .characters => {
            const n = try pc_pack.exportCharacters(init.io, arena, &iso, out_dir);
            try w.print("Exported {d} PC playable characters + characters.zon to {s}\n", .{ n, out_path });
        },
        .duels => {
            const res = try pc_pack.exportDuels(init.io, arena, &iso, out_dir);
            try w.print("Exported PC duel atlas ({d}x{d}, sha256={s}) + duel/presentation.zon to {s}\n", .{ res.atlas_w, res.atlas_h, &res.atlas_sha256, out_path });
        },
        .war => {
            const n = try pc_pack.exportWar(init.io, arena, &iso, out_dir);
            try w.print("Exported {d} PC war scenarios + 8 unit sheets + war/war.zon to {s}\n", .{ n, out_path });
        },
        .battle => {
            const b = try pc_pack.exportBattle(init.io, arena, &iso, out_dir);
            try w.print("Exported PC battle assets: {d} monsters, {d} magic ({d} frames), {d} grounds -> {s}/battle/battle.zon\n", .{ b.monsters, b.magic, b.total_frames, b.grounds, out_path });
        },
        .minigames => {
            const n = try pc_pack.exportMinigames(init.io, arena, &iso, out_dir);
            try w.print("Exported {d} PC minigame sheets -> {s}/minigames/minigames.zon\n", .{ n, out_path });
        },
        .areas => {
            const a = try pc_pack.exportAreas(init.io, arena, &iso, out_dir);
            try w.print("Exported PC sheets: areas={d} world={d} scene_ui={d} other={d} omake={d} -> {s}/areas/areas.zon\n", .{ a.areas, a.world, a.scene_ui, a.other, a.omake, out_path });
        },
        .audio => {
            const res = try pc_pack.exportAudio(init.io, arena, &iso, out_dir);
            try w.print("Exported {d} PC music roles + {d} jukebox tracks + ZON manifests to {s}\n", .{ res.roles, res.jukebox, out_path });
        },
        .sfx => {
            const res = try pc_pack.exportSfx(init.io, arena, &iso, out_dir);
            try w.print("Exported PC SFX: field={d} battle={d} -> {s}/audio/sfx/sfx.zon\n", .{ res.field, res.battle, out_path });
        },
        .movie => {
            const m = try pc_avi.exportOpeningMovie(init.io, arena, &iso, out_dir);
            try w.print("Exported PC opening movie: {d}x{d} @ {d}fps, {d} frames (audio {d}Hz) -> {s}/video/opening.sjv\n", .{ m.width, m.height, m.fps, m.frames, m.audio_rate, out_path });
        },
        .maps => {
            const m = try pc_dat.exportAll(init.io, arena, &iso, out_dir);
            try w.print("Exported PC G1 DAT maps: files={d} (dungeons={d} villages={d} houses={d} rooms={d} exact_eof={d}/{d}) -> {s}/maps/maps.zon\n", .{ m.files, m.dungeons, m.villages, m.houses, m.total_rooms, m.exact_eof, m.files, out_path });
        },
        .tables => {
            const t = try pc_datadll.exportTables(init.io, arena, &iso, out_dir);
            try w.print("Exported PC DATADLL tables: items={d} weapons={d} chars={d} monsters={d} -> {s}/tables/datadll.zon\n", .{ t.items, t.weapons, t.characters, t.monsters, out_path });
        },
        .package => {
            const p = try pc_package.compilePackage(init.io, arena, &iso, out_dir, false, with_movie);
            try w.print("Compiled standalone PC bootable package ({t}): rooms={d} (houses={d} world_maps={d}) npcs={d} story_msgs={d} start={s}@({d},{d}) party={d} enemies={d} war={d} movie={} -> {s}\n", .{
                iso.info.release, p.rooms, p.houses, p.world_maps, p.npcs, p.story_messages, p.start_room, p.start_x, p.start_y, p.party, p.enemies, p.war_scenarios, p.has_movie, out_path,
            });
        },
        .world => {
            const p = try pc_package.compilePackage(init.io, arena, &iso, out_dir, true, with_movie);
            try w.print("Compiled full-world PC bootable package ({t}): rooms={d} (houses={d} world_maps={d}) npcs={d} story_msgs={d} start={s}@({d},{d}) party={d} enemies={d} war={d} movie={} -> {s}\n", .{
                iso.info.release, p.rooms, p.houses, p.world_maps, p.npcs, p.story_messages, p.start_room, p.start_x, p.start_y, p.party, p.enemies, p.war_scenarios, p.has_movie, out_path,
            });
        },
        .all => {
            const np = try pc_pack.exportPortraits(init.io, arena, &iso, out_dir);
            const nc = try pc_pack.exportCharacters(init.io, arena, &iso, out_dir);
            const duel = try pc_pack.exportDuels(init.io, arena, &iso, out_dir);
            const nw = try pc_pack.exportWar(init.io, arena, &iso, out_dir);
            const bat = try pc_pack.exportBattle(init.io, arena, &iso, out_dir);
            const nm = try pc_pack.exportMinigames(init.io, arena, &iso, out_dir);
            const ar = try pc_pack.exportAreas(init.io, arena, &iso, out_dir);
            const aud = try pc_pack.exportAudio(init.io, arena, &iso, out_dir);
            const sfx = try pc_pack.exportSfx(init.io, arena, &iso, out_dir);
            const summary = try zon.stringifyAlloc(arena, .{
                .schema = "suikoden-pc-asset-pack/1",
                .release = @tagName(iso.info.release),
                .portraits = np,
                .characters = nc,
                .duel_atlas_w = duel.atlas_w,
                .duel_atlas_h = duel.atlas_h,
                .duel_atlas_sha256 = &duel.atlas_sha256,
                .war_scenarios = nw,
                .battle_monsters = bat.monsters,
                .battle_magic = bat.magic,
                .battle_grounds = bat.grounds,
                .minigames = nm,
                .area_sheets = ar.areas,
                .world_sheets = ar.world,
                .scene_ui_sheets = ar.scene_ui,
                .other_sheets = ar.other,
                .omake_sheets = ar.omake,
                .audio_roles = aud.roles,
                .jukebox_tracks = aud.jukebox,
                .sfx_field = sfx.field,
                .sfx_battle = sfx.battle,
            });
            try out_dir.writeFile(init.io, .{ .sub_path = "pack.zon", .data = summary });
            try w.print("Exported complete PC asset pack ({t}) -> {s}/pack.zon (portraits={d}, characters={d}, duel={d}x{d}, war={d}, battle={d}/{d}/{d}, minigames={d}, areas={d}+{d}+{d}+{d}+{d}, audio={d}+{d}, sfx={d}+{d})\n", .{
                iso.info.release, out_path, np, nc, duel.atlas_w, duel.atlas_h, nw, bat.monsters, bat.magic, bat.grounds, nm, ar.areas, ar.world, ar.scene_ui, ar.other, ar.omake, aud.roles, aud.jukebox, sfx.field, sfx.battle,
            });
        },
    }
    try w.flush();
}
