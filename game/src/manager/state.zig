//! Headless Manager state, asset index (sheets, .bgr555, clips, portraits, audio, dialogues), and animation helpers.
const std = @import("std");
const battle = @import("battle");
const bgr555 = @import("manager_bgr555");
const field = @import("field");
const journey_boot = @import("journey_boot");

pub const Tab = enum(usize) {
    rip_manage = 0,
    maps = 1,
    sprites = 2,
    audio_text = 3,
    playground = 4,

    pub fn label(self: Tab) []const u8 {
        return switch (self) {
            .rip_manage => "1. Rip & Manage",
            .maps => "2. Maps & Rooms",
            .sprites => "3. Sprites & Anims",
            .audio_text => "4. Audio & Text",
            .playground => "5. Combat Playground",
        };
    }
};

pub const AssetCategory = enum(usize) {
    sheets = 0,
    raw_bgr555 = 1,
    field_clips = 2,
    battle_clips = 3,
    portraits = 4,

    pub fn label(self: AssetCategory) []const u8 {
        return switch (self) {
            .sheets => "PNG Sheets",
            .raw_bgr555 => "Raw BGR555",
            .field_clips => "Field Clips",
            .battle_clips => "Battle Clips",
            .portraits => "Portraits",
        };
    }
};

pub const speed_multipliers = [_]f32{ 0.25, 0.5, 1.0, 2.0 };
pub const speed_labels = [_][]const u8{ "0.25x", "0.5x", "1x", "2x" };

pub const FileAsset = struct {
    label: []const u8,
    rel_path: []const u8,
    abs_path: []const u8,
    is_psx15_logo: bool = false,
};

pub const ClipFrame = struct {
    rect: field.Rect,
    anchor_x: i32 = 0,
    anchor_y: i32 = 0,
    ticks: u16 = 8,
};

pub const AnimClip = struct {
    group_label: []const u8,
    clip_label: []const u8,
    atlas_rel: []const u8,
    frames: []const ClipFrame,
};

pub const AnimGroup = struct {
    label: []const u8,
    clip_start: usize,
    clip_count: usize,
};

pub const PortraitEntry = struct {
    label: []const u8,
    atlas_rel: []const u8,
    rect: field.Rect,
};

pub const DialogueEntry = struct {
    room_id: []const u8,
    source_label: []const u8,
    text: []const u8,
    portrait: ?field.Rect = null,
};

pub const AssetIndex = struct {
    arena: std.heap.ArenaAllocator,
    sheets: []FileAsset = &.{},
    raw_textures: []FileAsset = &.{},
    field_groups: []AnimGroup = &.{},
    field_clips: []AnimClip = &.{},
    battle_groups: []AnimGroup = &.{},
    battle_clips: []AnimClip = &.{},
    portraits: []PortraitEntry = &.{},
    audio_tracks: []FileAsset = &.{},
    dialogues: []DialogueEntry = &.{},

    pub fn deinit(self: *AssetIndex) void {
        self.arena.deinit();
    }

    pub fn scan(
        io: std.Io,
        gpa: std.mem.Allocator,
        pkg_dir: []const u8,
        boot_opt: ?*const journey_boot.Boot,
    ) !AssetIndex {
        var arena = std.heap.ArenaAllocator.init(gpa);
        errdefer arena.deinit();
        const alloc = arena.allocator();

        var sheets: std.ArrayList(FileAsset) = .empty;
        var raw_textures: std.ArrayList(FileAsset) = .empty;
        var audio_tracks: std.ArrayList(FileAsset) = .empty;

        try scanDirRecursive(io, alloc, pkg_dir, "", 0, &sheets, &raw_textures, &audio_tracks);

        const LessAsset = struct {
            fn less(_: void, a: FileAsset, b: FileAsset) bool {
                return std.ascii.orderIgnoreCase(a.rel_path, b.rel_path) == .lt;
            }
        };
        std.mem.sort(FileAsset, sheets.items, {}, LessAsset.less);
        std.mem.sort(FileAsset, raw_textures.items, {}, LessAsset.less);
        std.mem.sort(FileAsset, audio_tracks.items, {}, LessAsset.less);

        var field_groups: std.ArrayList(AnimGroup) = .empty;
        var field_clips: std.ArrayList(AnimClip) = .empty;
        var battle_groups: std.ArrayList(AnimGroup) = .empty;
        var battle_clips: std.ArrayList(AnimClip) = .empty;
        var portraits: std.ArrayList(PortraitEntry) = .empty;
        var dialogues: std.ArrayList(DialogueEntry) = .empty;

        if (boot_opt) |boot| {
            // 1. Field clips: Hero 4-direction clips + Room animated props + NPC idle sprites
            {
                const clip_start = field_clips.items.len;
                for (boot.bundle.package.player_clips) |clip| {
                    const frames = try alloc.alloc(ClipFrame, clip.frames.len);
                    for (clip.frames, 0..) |f, i| {
                        frames[i] = .{ .rect = f.rect, .anchor_x = f.anchor_x, .anchor_y = f.anchor_y, .ticks = @max(@as(u16, 1), f.ticks) };
                    }
                    try field_clips.append(alloc, .{
                        .group_label = "Hero (Player)",
                        .clip_label = @tagName(clip.direction),
                        .atlas_rel = "atlas.png",
                        .frames = frames,
                    });
                }
                if (field_clips.items.len > clip_start) {
                    try field_groups.append(alloc, .{
                        .label = "Hero (Player)",
                        .clip_start = clip_start,
                        .clip_count = field_clips.items.len - clip_start,
                    });
                }
            }

            // Room animated props & NPC sprites (capped cleanly so huge packages stay instant)
            for (boot.bundle.package.rooms) |room| {
                const start = field_clips.items.len;
                for (room.npcs) |npc| {
                    if (npc.sprite) |f| {
                        const frames = try alloc.alloc(ClipFrame, 1);
                        frames[0] = .{ .rect = f.rect, .anchor_x = f.anchor_x, .anchor_y = f.anchor_y, .ticks = 12 };
                        try field_clips.append(alloc, .{
                            .group_label = room.id,
                            .clip_label = if (npc.name.len > 0) npc.name else npc.id,
                            .atlas_rel = "atlas.png",
                            .frames = frames,
                        });
                    }
                }
                for (room.draws, 0..) |d, di| {
                    if (d.frames.len > 1) {
                        const frames = try alloc.alloc(ClipFrame, d.frames.len);
                        for (d.frames, 0..) |f, fi| {
                            frames[fi] = .{ .rect = f.rect, .anchor_x = 0, .anchor_y = 0, .ticks = @max(@as(u16, 1), f.ticks) };
                        }
                        try field_clips.append(alloc, .{
                            .group_label = room.id,
                            .clip_label = try std.fmt.allocPrint(alloc, "prop_{d}", .{di}),
                            .atlas_rel = room.scenery_atlas orelse "atlas.png",
                            .frames = frames,
                        });
                    }
                }
                if (field_clips.items.len > start) {
                    try field_groups.append(alloc, .{
                        .label = room.id,
                        .clip_start = start,
                        .clip_count = field_clips.items.len - start,
                    });
                }
            }

            // 2. Battle party & enemy animation clips (`battle/actors.png`)
            try appendBattleProfileGroups(alloc, "Party: ", boot.bundle.combat.party, &battle_groups, &battle_clips);
            try appendBattleProfileGroups(alloc, "Enemy: ", boot.bundle.combat.enemies, &battle_groups, &battle_clips);

            // 3. Portraits (S2 actors + S1 NPC portraits)
            if (boot.bundle.s2_events) |ev| {
                for (ev.rooms) |rm| {
                    for (rm.actors) |actor| {
                        if (actor.portrait) |rect| {
                            const lbl = if (actor.name.len > 0)
                                try std.fmt.allocPrint(alloc, "{s} ({s})", .{ actor.name, rm.room_id })
                            else
                                try std.fmt.allocPrint(alloc, "char_{d} ({s})", .{ actor.char_id, rm.room_id });
                            try portraits.append(alloc, .{ .label = lbl, .atlas_rel = "atlas.png", .rect = rect });
                        }
                    }
                }
            }
            for (boot.bundle.package.rooms) |room| {
                for (room.npcs) |npc| {
                    if (npc.portrait) |rect| {
                        const lbl = if (npc.name.len > 0)
                            try std.fmt.allocPrint(alloc, "{s} ({s})", .{ npc.name, room.id })
                        else
                            try std.fmt.allocPrint(alloc, "{s} ({s})", .{ npc.id, room.id });
                        try portraits.append(alloc, .{ .label = lbl, .atlas_rel = "atlas.png", .rect = rect });
                    }
                }
            }

            // 4. Searchable Dialogues (S2 s2_events or S1 room.npcs/events)
            if (boot.bundle.s2_events) |ev| {
                for (ev.rooms) |room| {
                    for (room.dialogues, 0..) |line, di| {
                        if (line.len == 0) continue;
                        try dialogues.append(alloc, .{
                            .room_id = room.room_id,
                            .source_label = try std.fmt.allocPrint(alloc, "dlg[{d}]", .{di}),
                            .text = line,
                        });
                    }
                    for (room.dialogue_banks, 0..) |bank, bi| {
                        for (bank, 0..) |line, li| {
                            if (line.len == 0) continue;
                            try dialogues.append(alloc, .{
                                .room_id = room.room_id,
                                .source_label = try std.fmt.allocPrint(alloc, "bank {d}:{d}", .{ bi, li }),
                                .text = line,
                            });
                        }
                    }
                }
            } else {
                for (boot.bundle.package.rooms) |room| {
                    for (room.npcs) |npc| {
                        for (npc.pages, 0..) |page, pi| {
                            if (page.len == 0) continue;
                            try dialogues.append(alloc, .{
                                .room_id = room.id,
                                .source_label = try std.fmt.allocPrint(alloc, "{s} p{d}", .{ if (npc.name.len > 0) npc.name else npc.id, pi }),
                                .text = page,
                                .portrait = npc.portrait,
                            });
                        }
                    }
                    for (room.events) |ev| {
                        for (ev.pages, 0..) |page, pi| {
                            if (page.len == 0) continue;
                            try dialogues.append(alloc, .{
                                .room_id = room.id,
                                .source_label = try std.fmt.allocPrint(alloc, "{s} p{d}", .{ ev.name, pi }),
                                .text = page,
                            });
                        }
                    }
                }
            }
        }

        return .{
            .arena = arena,
            .sheets = try sheets.toOwnedSlice(alloc),
            .raw_textures = try raw_textures.toOwnedSlice(alloc),
            .field_groups = try field_groups.toOwnedSlice(alloc),
            .field_clips = try field_clips.toOwnedSlice(alloc),
            .battle_groups = try battle_groups.toOwnedSlice(alloc),
            .battle_clips = try battle_clips.toOwnedSlice(alloc),
            .portraits = try portraits.toOwnedSlice(alloc),
            .audio_tracks = try audio_tracks.toOwnedSlice(alloc),
            .dialogues = try dialogues.toOwnedSlice(alloc),
        };
    }
};

fn appendBattleProfileGroups(
    alloc: std.mem.Allocator,
    prefix: []const u8,
    profiles: []const battle.Profile,
    groups: *std.ArrayList(AnimGroup),
    clips: *std.ArrayList(AnimClip),
) !void {
    for (profiles) |prof| {
        const start = clips.items.len;
        const g_label = try std.fmt.allocPrint(alloc, "{s}{s}", .{ prefix, if (prof.name.len > 0) prof.name else prof.id });

        // Idle sprite frame
        {
            const f = try alloc.alloc(ClipFrame, 1);
            f[0] = .{ .rect = prof.sprite.rect, .anchor_x = prof.sprite.anchor_x, .anchor_y = prof.sprite.anchor_y, .ticks = 12 };
            try clips.append(alloc, .{ .group_label = g_label, .clip_label = "Idle", .atlas_rel = "battle/actors.png", .frames = f });
        }
        if (prof.attack.len > 0) {
            const frames = try alloc.alloc(ClipFrame, prof.attack.len);
            for (prof.attack, 0..) |f, i| {
                frames[i] = .{ .rect = f.pose.rect, .anchor_x = f.pose.anchor_x, .anchor_y = f.pose.anchor_y, .ticks = @max(@as(u16, 1), f.ticks) };
            }
            try clips.append(alloc, .{ .group_label = g_label, .clip_label = "Attack", .atlas_rel = "battle/actors.png", .frames = frames });
        }
        if (prof.cast.len > 0) {
            const frames = try alloc.alloc(ClipFrame, prof.cast.len);
            for (prof.cast, 0..) |f, i| {
                frames[i] = .{ .rect = f.pose.rect, .anchor_x = f.pose.anchor_x, .anchor_y = f.pose.anchor_y, .ticks = @max(@as(u16, 1), f.ticks) };
            }
            try clips.append(alloc, .{ .group_label = g_label, .clip_label = "Cast", .atlas_rel = "battle/actors.png", .frames = frames });
        }
        if (prof.unite_attack.len > 0) {
            const frames = try alloc.alloc(ClipFrame, prof.unite_attack.len);
            for (prof.unite_attack, 0..) |f, i| {
                frames[i] = .{ .rect = f.pose.rect, .anchor_x = f.pose.anchor_x, .anchor_y = f.pose.anchor_y, .ticks = @max(@as(u16, 1), f.ticks) };
            }
            try clips.append(alloc, .{ .group_label = g_label, .clip_label = "Unite", .atlas_rel = "battle/actors.png", .frames = frames });
        }
        if (prof.revival_art) |rev| {
            if (rev.down.frames.len > 0) {
                const frames = try alloc.alloc(ClipFrame, rev.down.frames.len);
                for (rev.down.frames, 0..) |f, i| {
                    frames[i] = .{ .rect = f.pose.rect, .anchor_x = f.pose.anchor_x, .anchor_y = f.pose.anchor_y, .ticks = @max(@as(u16, 1), f.ticks) };
                }
                try clips.append(alloc, .{ .group_label = g_label, .clip_label = "KO / Down", .atlas_rel = "battle/actors.png", .frames = frames });
            }
        }
        try groups.append(alloc, .{ .label = g_label, .clip_start = start, .clip_count = clips.items.len - start });
    }
}

fn scanDirRecursive(
    io: std.Io,
    alloc: std.mem.Allocator,
    pkg_dir: []const u8,
    rel_prefix: []const u8,
    depth: u8,
    sheets: *std.ArrayList(FileAsset),
    raw_textures: *std.ArrayList(FileAsset),
    audio_tracks: *std.ArrayList(FileAsset),
) !void {
    if (depth > 3) return;
    const dir_path = if (rel_prefix.len == 0) pkg_dir else try std.fs.path.join(alloc, &.{ pkg_dir, rel_prefix });
    var dir = std.Io.Dir.cwd().openDir(io, dir_path, .{ .iterate = true }) catch return;
    defer dir.close(io);

    var it = dir.iterate();
    while (try it.next(io)) |entry| {
        if (entry.name.len == 0 or entry.name[0] == '.') continue;
        const rel = if (rel_prefix.len == 0)
            try alloc.dupe(u8, entry.name)
        else
            try std.fs.path.join(alloc, &.{ rel_prefix, entry.name });
        if (entry.kind == .directory) {
            try scanDirRecursive(io, alloc, pkg_dir, rel, depth + 1, sheets, raw_textures, audio_tracks);
        } else if (entry.kind == .file) {
            if (std.ascii.endsWithIgnoreCase(entry.name, ".png")) {
                if (sheets.items.len < 4096) {
                    const abs = try std.fs.path.join(alloc, &.{ pkg_dir, rel });
                    try sheets.append(alloc, .{ .label = rel, .rel_path = rel, .abs_path = abs });
                }
            } else if (std.ascii.endsWithIgnoreCase(entry.name, ".bgr555") or std.ascii.endsWithIgnoreCase(entry.name, ".psx15")) {
                if (raw_textures.items.len < 1024) {
                    const abs = try std.fs.path.join(alloc, &.{ pkg_dir, rel });
                    try raw_textures.append(alloc, .{
                        .label = rel,
                        .rel_path = rel,
                        .abs_path = abs,
                        .is_psx15_logo = std.ascii.endsWithIgnoreCase(entry.name, ".psx15"),
                    });
                }
            } else if (std.ascii.endsWithIgnoreCase(entry.name, ".wav")) {
                if (audio_tracks.items.len < 1024) {
                    const abs = try std.fs.path.join(alloc, &.{ pkg_dir, rel });
                    try audio_tracks.append(alloc, .{ .label = rel, .rel_path = rel, .abs_path = abs });
                }
            }
        }
    }
}

pub fn resolveClipFrame(frames: []const ClipFrame, elapsed_ticks: u32) usize {
    if (frames.len == 0) return 0;
    var total: u32 = 0;
    for (frames) |f| total +|= @max(@as(u16, 1), f.ticks);
    if (total == 0) return 0;
    var tick = elapsed_ticks % total;
    for (frames, 0..) |f, i| {
        const dur = @max(@as(u16, 1), f.ticks);
        if (tick < dur) return i;
        tick -= dur;
    }
    return 0;
}

pub fn matchesFilter(haystack: []const u8, needle: []const u8) bool {
    const trimmed = std.mem.trim(u8, needle, " \t\r\n");
    if (trimmed.len == 0) return true;
    if (trimmed.len > haystack.len) return false;
    var i: usize = 0;
    while (i + trimmed.len <= haystack.len) : (i += 1) {
        if (std.ascii.eqlIgnoreCase(haystack[i .. i + trimmed.len], trimmed)) return true;
    }
    return false;
}

pub fn bgrWidthValue(idx: usize) ?u32 {
    if (idx == 0) return null; // Auto
    if (idx - 1 < bgr555.width_presets.len) return bgr555.width_presets[idx - 1];
    return null;
}

test "resolveClipFrame cycles frame durations cleanly" {
    const frames = [_]ClipFrame{
        .{ .rect = .{ .x = 0, .y = 0, .w = 16, .h = 16 }, .ticks = 4 },
        .{ .rect = .{ .x = 16, .y = 0, .w = 16, .h = 16 }, .ticks = 8 },
    };
    try std.testing.expectEqual(@as(usize, 0), resolveClipFrame(&frames, 0));
    try std.testing.expectEqual(@as(usize, 0), resolveClipFrame(&frames, 3));
    try std.testing.expectEqual(@as(usize, 1), resolveClipFrame(&frames, 4));
    try std.testing.expectEqual(@as(usize, 1), resolveClipFrame(&frames, 11));
    try std.testing.expectEqual(@as(usize, 0), resolveClipFrame(&frames, 12));
}

test "matchesFilter performs case-insensitive substring matching" {
    try std.testing.expect(matchesFilter("Highland Camp (VA01)", ""));
    try std.testing.expect(matchesFilter("Highland Camp (VA01)", "va01"));
    try std.testing.expect(matchesFilter("Highland Camp (VA01)", "CAMP"));
    try std.testing.expect(!matchesFilter("Highland Camp (VA01)", "muse"));
}

test "AssetIndex.scan collects PNG, BGR555, PSX15, and WAV files without Boot" {
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const io = std.testing.io;

    try tmp.dir.createDirPath(io, "battle");
    try tmp.dir.createDirPath(io, "audio/bgm");
    try tmp.dir.writeFile(io, .{ .sub_path = "atlas.png", .data = "png" });
    try tmp.dir.writeFile(io, .{ .sub_path = "startup_logo.psx15", .data = "logo" });
    try tmp.dir.writeFile(io, .{ .sub_path = "battle/enemy.bgr555", .data = "raw" });
    try tmp.dir.writeFile(io, .{ .sub_path = "audio/bgm/theme.wav", .data = "wav" });

    const tmp_abs = try tmp.dir.realPathFileAlloc(io, ".", std.testing.allocator);
    defer std.testing.allocator.free(tmp_abs);

    var index = try AssetIndex.scan(io, std.testing.allocator, tmp_abs, null);
    defer index.deinit();

    try std.testing.expectEqual(@as(usize, 1), index.sheets.len);
    try std.testing.expectEqual(@as(usize, 2), index.raw_textures.len);
    try std.testing.expectEqual(@as(usize, 1), index.audio_tracks.len);
}
