//! Headless `--smoke` verification CLI for `suikoden-manager`.
const std = @import("std");
const bgr555 = @import("manager_bgr555");
const library = @import("manager_library");
const manager_state = @import("manager_state");
const playground = @import("manager_playground");

pub fn run(init: std.process.Init, maybe_pkg_dir: ?[]const u8) !void {
    const gpa = init.gpa;
    const io = init.io;
    const root = try library.defaultLibraryRoot(io, gpa, init.environ_map);
    defer gpa.free(root);

    var lib = try library.scanLibrary(io, gpa, root);
    defer lib.deinit();

    const pkg_dir: []const u8 = maybe_pkg_dir orelse if (lib.entries.len > 0) lib.entries[0].path else {
        std.debug.print("SMOKE OK: library_root={s} packages=0\n", .{root});
        return;
    };

    const info = try library.inspectPackageDir(io, init.arena.allocator(), pkg_dir, std.fs.path.basename(pkg_dir));
    var battle_cnt: usize = 0;
    var duel_cnt: usize = 0;
    var war_cnt: usize = 0;
    var rooms_cnt: usize = 0;

    if (playground.Playground.init(init, pkg_dir)) |pg| {
        defer pg.deinit();
        rooms_cnt = pg.boot.bundle.package.rooms.len;
        battle_cnt = pg.scenarioCount(.party_battle);
        duel_cnt = pg.scenarioCount(.duel);
        war_cnt = pg.scenarioCount(.war);

        var idx = try manager_state.AssetIndex.scan(io, gpa, pkg_dir, &pg.boot);
        defer idx.deinit();

        if (battle_cnt > 0) {
            pg.active_mode = .party_battle;
            pg.selected_index = 0;
            try pg.launchSelected();
            try pg.tickStep(2, .{}, .{});
        }
        if (duel_cnt > 0) {
            pg.active_mode = .duel;
            pg.selected_index = 0;
            try pg.launchSelected();
            try pg.duelCommand(.attack);
            try pg.tickStep(2, .{}, .{});
        }
        if (war_cnt > 0) {
            pg.active_mode = .war;
            pg.selected_index = 0;
            try pg.launchSelected();
            pg.warCommand(0);
            try pg.tickStep(2, .{}, .{});
        }

        std.debug.print(
            "SMOKE OK: pkg={s} kind={s} rooms={d} png={d} raw={d} field_clips={d} battle_clips={d} portraits={d} wav={d} dialogues={d} playground=(battles={d},duels={d},wars={d})\n",
            .{
                pkg_dir,
                if (info) |i| @tagName(i.kind) else "unknown",
                rooms_cnt,
                idx.sheets.len,
                idx.raw_textures.len,
                idx.field_clips.len,
                idx.battle_clips.len,
                idx.portraits.len,
                idx.audio_tracks.len,
                idx.dialogues.len,
                battle_cnt,
                duel_cnt,
                war_cnt,
            },
        );
    } else |_| {
        var idx = try manager_state.AssetIndex.scan(io, gpa, pkg_dir, null);
        defer idx.deinit();
        if (idx.raw_textures.len > 0) {
            const raw = try std.Io.Dir.cwd().readFileAlloc(io, idx.raw_textures[0].abs_path, gpa, .limited(8 * 1024 * 1024));
            defer gpa.free(raw);
            var dec = try bgr555.decodeRgba(gpa, raw, null, idx.raw_textures[0].is_psx15_logo);
            defer dec.deinit(gpa);
        }
        std.debug.print(
            "SMOKE OK (bundle-only): pkg={s} kind={s} png={d} raw={d} wav={d}\n",
            .{
                pkg_dir,
                if (info) |i| @tagName(i.kind) else "unknown",
                idx.sheets.len,
                idx.raw_textures.len,
                idx.audio_tracks.len,
            },
        );
    }
}
