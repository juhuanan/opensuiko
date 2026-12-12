//! Standalone PSP *Genso Suikoden I* (`ULJM-05086`) runtime package loader and
//! headless boot verifier.
//!
//! Mirrors `saturn_package.zig`: loads and validates a self-contained PSP content
//! directory compiled by `suikoden-psp-compiler compile-package` with zero PS1 disc
//! or PS1 canonical package dependency:
//!   - `manifest.zon` (`suikoden-psp-package/1`, 480x272 widescreen, 8-way movement)
//!   - `tables/mwo3_manifest.zon` (`suikoden-psp-tables/1`, `BOOT.BIN` ELF + 8 `MWo3` overlays)
//!   - `tables/s1_catalog.zon` (`suikoden-psp-s1-catalog/1`, 108 chars, 179 items, 48 runes, inn price)
//!   - `events/manifest.zon` (`suikoden-psp-events/1`, `village_work` rooms + `vb6` inn parity)
//!   - `rooms/manifest.zon` (`suikoden-psp-rooms/1`, rendered widescreen room PNGs)
//!   - `portraits/manifest.zon`, `characters/manifest.zon`, `screens/manifest.zon`
//!   - `bgm/manifest.zon` (`suikoden-psp-bgm/1`) and `sfx/manifest.zon` (`suikoden-psp-sfx/1`)
//!   - optional `font/manifest.zon` (`suikoden-psp-font/1`, 16x16 PSP Japanese atlas)
//!   - `gallery/manifest.zon` (`suikoden-psp-gallery/1`, 5 Omake modes + 4 `0x1C00` `g1mem` snapshots)
const std = @import("std");
const gallery = @import("gallery");
const viewport = @import("viewport");
const zon_load = @import("zon_load");

pub const pack_schema = "suikoden-psp-package/1";
pub const tables_schema = "suikoden-psp-tables/1";
pub const catalog_schema = "suikoden-psp-s1-catalog/1";
pub const events_schema = "suikoden-psp-events/1";
pub const rooms_schema = "suikoden-psp-rooms/1";
pub const graphics_schema = "suikoden-psp-graphics/1";
pub const bgm_schema = "suikoden-psp-bgm/1";
pub const sfx_schema = "suikoden-psp-sfx/1";
pub const font_schema = "suikoden-psp-font/1";
pub const gallery_schema = "suikoden-psp-gallery/1";
pub const g1mem_snapshot_bytes: usize = 0x1C00;

pub const s2_pack_schema = "suikoden2-psp-package/1";
pub const s2_screens_schema = "suikoden2-psp-screens/1";
pub const s2_font_schema = "suikoden2-psp-font/1";
pub const s2_characters_schema = "suikoden2-psp-characters/1";
pub const s2_portraits_schema = "suikoden2-psp-portraits/1";
pub const s2_gallery_schema = "suikoden2-psp-gallery/1";
pub const g2mem_snapshot_bytes: usize = 0x4CFC;

pub const Diagnostic = struct {
    path: []const u8 = "",
    cause: ?anyerror = null,
    path_storage: [512]u8 = undefined,

    pub fn record(self: *Diagnostic, path: []const u8, err: anyerror) anyerror {
        const n = @min(path.len, self.path_storage.len);
        @memcpy(self.path_storage[0..n], path[0..n]);
        self.path = self.path_storage[0..n];
        self.cause = err;
        return err;
    }
};

pub const ViewportSpec = struct {
    width: u16,
    height: u16,
    widescreen: bool,
};

pub const SummaryHeader = struct {
    overlays_verified: usize,
    event_rooms: usize,
    total_actors: usize,
    vb6_inn_verified: bool,
    vb6_inn_price: u16 = 100,
    rooms_rendered: usize = 0,
    npc_sheets_written: usize = 0,
    portraits_written: usize = 0,
    character_sheets_written: usize = 0,
    screens_written: usize = 0,
    world_minimaps_written: usize = 0,
    minigame_sheets_written: usize = 0,
    font_glyphs: usize = 0,
    duels_written: usize = 0,
    war_images_written: usize = 0,
    text_files_written: usize = 0,
    bgm_tracks_written: usize = 0,
    sfx_wavs_written: usize = 0,
    movies_written: usize = 0,
    event_snapshots: usize = 0,
};

pub const PackHeader = struct {
    schema: []const u8,
    release: []const u8,
    disc_id: []const u8,
    disc_version: []const u8,
    title: []const u8,
    viewport: ViewportSpec,
    movement_directions: u8,
    summary: SummaryHeader,
};

pub const BootElfInfo = struct {
    entry_va: u32,
    phoff: u32,
    phnum: u16,
    shoff: u32,
    shnum: u16,
    load_vaddr: u32,
    load_filesz: u32,
    load_memsz: u32,
};

pub const OverlayRecord = struct {
    path: []const u8,
    name: []const u8,
    overlay_id: u32,
    load_va: u32,
    img_size: u32,
    reloc_size: u32,
    bss_size: u32,
};

pub const TablesManifest = struct {
    schema: []const u8,
    boot_elf: BootElfInfo,
    overlays: []const OverlayRecord,
};

pub const S1Catalog = struct {
    schema: []const u8,
    vb6_inn_price_per_member: u16,
    characters: []const []const u8,
    items: []const []const u8,
    runes: []const []const u8,
};

pub const EventRoomRecord = struct {
    area: []const u8,
    slot: usize,
    room_id: u16,
    actor_count: u16,
    flags: u16,
    text_indices: u16,
    script_bytes: usize,
};

pub const EventsManifest = struct {
    schema: []const u8,
    engine: []const u8,
    areas_processed: usize,
    total_actors: usize,
    vb6_inn_parity: bool,
    rooms: []const EventRoomRecord,
};

pub const RoomImageRecord = struct {
    area: []const u8,
    room_chunk: usize,
    tiles_w: u16,
    tiles_h: u16,
    width_px: u32,
    height_px: u32,
    file: []const u8,
};

pub const RoomsManifest = struct {
    schema: []const u8,
    areas_processed: usize,
    rooms: []const RoomImageRecord,
};

pub const GraphicRecord = struct {
    source: []const u8,
    index: usize,
    width: u32,
    height: u32,
    file: []const u8,
};

pub const GraphicsManifest = struct {
    schema: []const u8,
    category: []const u8,
    count: usize,
    images: []const GraphicRecord,
};

pub const BgmTrackRecord = struct {
    bank: []const u8,
    index: usize,
    bytes: usize,
    file: []const u8,
};

pub const BgmManifest = struct {
    schema: []const u8,
    format: []const u8,
    tracks: []const BgmTrackRecord,
};

pub const SfxWavRecord = struct {
    bank: []const u8,
    subbank: usize,
    slot: usize,
    sample_rate: u32,
    frames: usize,
    file: []const u8,
};

pub const SfxManifest = struct {
    schema: []const u8,
    codec: []const u8,
    wavs: []const SfxWavRecord,
};

pub const FontManifest = struct {
    schema: []const u8,
    glyph_dim: u16,
    glyph_count: usize,
    mapped_codepoints: usize,
    atlas_file: []const u8,
    atlas_width: u32,
    atlas_height: u32,
};

pub const GalleryManifest = struct {
    schema: []const u8,
    modes: []const []const u8,
    omake_menu_screen: []const u8,
    sound_mode_tracks: usize,
    movie_count: usize,
    opening_saturn_movie: []const u8,
    event_snapshots: []const []const u8,
};

pub const BootSession = struct {
    disc_id: []const u8,
    disc_version: []const u8,
    hero_name: []const u8,
    viewport_mode: viewport.Mode,
    movement_directions: u8,
    overlays_verified: usize,
    character_slots: usize,
    item_count: usize,
    rune_count: usize,
    event_room_count: usize,
    rendered_room_count: usize,
    vb6_inn_price: u16,
    bgm_track_count: usize,
    sfx_wav_count: usize,
    gallery_sound_tracks: usize,
    gallery_movies: usize,
    gallery_snapshots: usize,
};

pub const Package = struct {
    arena: std.heap.ArenaAllocator,
    header: PackHeader,
    tables: TablesManifest,
    catalog: S1Catalog,
    events: EventsManifest,
    rooms: RoomsManifest,
    portraits: GraphicsManifest,
    characters: GraphicsManifest,
    screens: GraphicsManifest,
    bgm: BgmManifest,
    sfx: SfxManifest,
    font: ?FontManifest = null,
    gallery_manifest: GalleryManifest,

    pub fn deinit(self: *Package) void {
        self.arena.deinit();
        self.* = undefined;
    }

    pub fn bootNewGame(self: *const Package) !BootSession {
        if (self.catalog.characters.len == 0 or self.catalog.items.len == 0) return error.EmptyPspCatalog;
        if (!self.events.vb6_inn_parity) return error.UnverifiedVb6InnParity;
        const hero_name = if (self.catalog.characters.len > 65 and self.catalog.characters[65].len > 0)
            std.mem.trim(u8, self.catalog.characters[65], " \t")
        else
            "Tir";
        return .{
            .disc_id = self.header.disc_id,
            .disc_version = self.header.disc_version,
            .hero_name = if (hero_name.len > 0) hero_name else "Tir",
            .viewport_mode = viewport.Mode.fromSettings(self.header.viewport.widescreen, true),
            .movement_directions = self.header.movement_directions,
            .overlays_verified = self.tables.overlays.len,
            .character_slots = self.catalog.characters.len,
            .item_count = self.catalog.items.len,
            .rune_count = self.catalog.runes.len,
            .event_room_count = self.events.rooms.len,
            .rendered_room_count = self.rooms.rooms.len,
            .vb6_inn_price = self.catalog.vb6_inn_price_per_member,
            .bgm_track_count = self.bgm.tracks.len,
            .sfx_wav_count = self.sfx.wavs.len,
            .gallery_sound_tracks = self.gallery_manifest.sound_mode_tracks,
            .gallery_movies = self.gallery_manifest.movie_count,
            .gallery_snapshots = self.gallery_manifest.event_snapshots.len,
        };
    }

    pub fn buildGalleryCatalog(self: *const Package, allocator: std.mem.Allocator) !struct {
        catalog: gallery.Catalog,
        movies: []gallery.MovieEntry,
        events: []gallery.EventEntry,
    } {
        const movies = try allocator.alloc(gallery.MovieEntry, 1);
        movies[0] = .{
            .id = "saturn_opening",
            .path = self.gallery_manifest.opening_saturn_movie,
        };

        const events = try allocator.alloc(gallery.EventEntry, self.gallery_manifest.event_snapshots.len);
        for (self.gallery_manifest.event_snapshots, 0..) |snap_path, i| {
            events[i] = .{
                .index = @intCast(i),
                .id = std.fs.path.stem(snap_path),
                .snapshot_path = snap_path,
            };
        }

        return .{
            .catalog = .{
                .sound_track_count = @intCast(@min(self.gallery_manifest.sound_mode_tracks, std.math.maxInt(u16))),
                .movies = movies,
                .events = events,
                .has_full_ending = true,
            },
            .movies = movies,
            .events = events,
        };
    }

    pub fn load(
        allocator: std.mem.Allocator,
        io: std.Io,
        dir: std.Io.Dir,
        verify_media: bool,
        diag: *Diagnostic,
    ) !Package {
        var arena = std.heap.ArenaAllocator.init(allocator);
        errdefer arena.deinit();
        const a = arena.allocator();

        // 1. Top-level manifest.zon
        const hdr_bytes = try readBounded(dir, io, a, "manifest.zon", 32 * 1024, diag);
        const header = (zon_load.parseWire(PackHeader, a, hdr_bytes, .{ .ignore_unknown_fields = true }) catch |e|
            return diag.record("manifest.zon", e)).value;
        if (!std.mem.eql(u8, header.schema, pack_schema)) {
            return diag.record("manifest.zon", error.UnsupportedPspPackageSchema);
        }
        if (header.viewport.width != 480 or header.viewport.height != 272 or !header.viewport.widescreen) {
            return diag.record("manifest.zon", error.InvalidPspViewport);
        }
        if (header.movement_directions != 8) {
            return diag.record("manifest.zon", error.InvalidMovementDirections);
        }

        // 2. MWo3 overlays & BOOT.BIN ELF manifest
        const tbl_bytes = try readBounded(dir, io, a, "tables/mwo3_manifest.zon", 1024 * 1024, diag);
        const tables = (zon_load.parseWire(TablesManifest, a, tbl_bytes, .{ .ignore_unknown_fields = true }) catch |e|
            return diag.record("tables/mwo3_manifest.zon", e)).value;
        if (!std.mem.eql(u8, tables.schema, tables_schema) or tables.overlays.len == 0) {
            return diag.record("tables/mwo3_manifest.zon", error.InvalidPspTablesManifest);
        }

        // 3. S1 catalog (characters, items, runes, vb6 inn price)
        const cat_bytes = try readBounded(dir, io, a, "tables/s1_catalog.zon", 256 * 1024, diag);
        const catalog = (zon_load.parseWire(S1Catalog, a, cat_bytes, .{ .ignore_unknown_fields = true }) catch |e|
            return diag.record("tables/s1_catalog.zon", e)).value;
        if (!std.mem.eql(u8, catalog.schema, catalog_schema) or catalog.vb6_inn_price_per_member == 0) {
            return diag.record("tables/s1_catalog.zon", error.InvalidPspCatalog);
        }

        // 4. VILLAGE_WORK event manifest
        const ev_bytes = try readBounded(dir, io, a, "events/manifest.zon", 8 * 1024 * 1024, diag);
        const events = (zon_load.parseWire(EventsManifest, a, ev_bytes, .{ .ignore_unknown_fields = true }) catch |e|
            return diag.record("events/manifest.zon", e)).value;
        if (!std.mem.eql(u8, events.schema, events_schema) or !std.mem.eql(u8, events.engine, "village_work") or !events.vb6_inn_parity) {
            return diag.record("events/manifest.zon", error.InvalidPspEventsManifest);
        }

        // 5. Rendered rooms manifest
        const rm_bytes = try readBounded(dir, io, a, "rooms/manifest.zon", 4 * 1024 * 1024, diag);
        const rooms = (zon_load.parseWire(RoomsManifest, a, rm_bytes, .{ .ignore_unknown_fields = true }) catch |e|
            return diag.record("rooms/manifest.zon", e)).value;
        if (!std.mem.eql(u8, rooms.schema, rooms_schema)) {
            return diag.record("rooms/manifest.zon", error.InvalidPspRoomsManifest);
        }
        if (verify_media) {
            for (rooms.rooms) |rm| {
                try verifyPngIhdr(dir, io, rm.file, rm.width_px, rm.height_px, diag);
            }
        }

        // 6. Portraits, character sheets, and widescreen screens manifests
        const portraits = try loadGraphicsManifest(dir, io, a, "portraits/manifest.zon", "portraits", verify_media, diag);
        const characters = try loadGraphicsManifest(dir, io, a, "characters/manifest.zon", "characters", verify_media, diag);
        const screens = try loadGraphicsManifest(dir, io, a, "screens/manifest.zon", "screens", verify_media, diag);

        // 7. BGM & SFX manifests
        const bgm_bytes = try readBounded(dir, io, a, "bgm/manifest.zon", 4 * 1024 * 1024, diag);
        const bgm = (zon_load.parseWire(BgmManifest, a, bgm_bytes, .{ .ignore_unknown_fields = true }) catch |e|
            return diag.record("bgm/manifest.zon", e)).value;
        if (!std.mem.eql(u8, bgm.schema, bgm_schema)) {
            return diag.record("bgm/manifest.zon", error.InvalidPspBgmManifest);
        }
        if (verify_media and bgm.tracks.len > 0) {
            try verifyFilePrefix(dir, io, bgm.tracks[0].file, "RIFF", diag);
        }

        const sfx_bytes = try readBounded(dir, io, a, "sfx/manifest.zon", 8 * 1024 * 1024, diag);
        const sfx = (zon_load.parseWire(SfxManifest, a, sfx_bytes, .{ .ignore_unknown_fields = true }) catch |e|
            return diag.record("sfx/manifest.zon", e)).value;
        if (!std.mem.eql(u8, sfx.schema, sfx_schema)) {
            return diag.record("sfx/manifest.zon", error.InvalidPspSfxManifest);
        }
        if (verify_media and sfx.wavs.len > 0) {
            try verifyFilePrefix(dir, io, sfx.wavs[0].file, "RIFF", diag);
        }

        // 8. Optional PSP Japanese font manifest
        var font_manifest: ?FontManifest = null;
        if (dir.readFileAlloc(io, "font/manifest.zon", a, .limited(2 * 1024 * 1024))) |font_bytes| {
            const fm = (zon_load.parseWire(FontManifest, a, font_bytes, .{ .ignore_unknown_fields = true }) catch |e|
                return diag.record("font/manifest.zon", e)).value;
            if (!std.mem.eql(u8, fm.schema, font_schema) or fm.glyph_count == 0) {
                return diag.record("font/manifest.zon", error.InvalidPspFontManifest);
            }
            if (verify_media) {
                try verifyPngIhdr(dir, io, fm.atlas_file, fm.atlas_width, fm.atlas_height, diag);
            }
            font_manifest = fm;
        } else |err| switch (err) {
            error.FileNotFound => {},
            else => return diag.record("font/manifest.zon", err),
        }

        // 9. Gallery / Omake manifest + 0x1C00 g1mem snapshot size check
        const gal_bytes = try readBounded(dir, io, a, "gallery/manifest.zon", 64 * 1024, diag);
        const gal = (zon_load.parseWire(GalleryManifest, a, gal_bytes, .{ .ignore_unknown_fields = true }) catch |e|
            return diag.record("gallery/manifest.zon", e)).value;
        if (!std.mem.eql(u8, gal.schema, gallery_schema) or gal.modes.len != gallery.Mode.count) {
            return diag.record("gallery/manifest.zon", error.InvalidPspGalleryManifest);
        }
        if (verify_media) {
            try verifyPngIhdr(dir, io, gal.omake_menu_screen, 480, 272, diag);
            for (gal.event_snapshots) |snap_path| {
                const snap = try readBounded(dir, io, a, snap_path, g1mem_snapshot_bytes + 16, diag);
                if (snap.len != g1mem_snapshot_bytes) {
                    return diag.record(snap_path, error.InvalidPspSnapshotSize);
                }
            }
        }

        return .{
            .arena = arena,
            .header = header,
            .tables = tables,
            .catalog = catalog,
            .events = events,
            .rooms = rooms,
            .portraits = portraits,
            .characters = characters,
            .screens = screens,
            .bgm = bgm,
            .sfx = sfx,
            .font = font_manifest,
            .gallery_manifest = gal,
        };
    }
};

/// Fast probe to distinguish a standalone PSP *Genso Suikoden I* content package
/// (`manifest.zon` with `suikoden-psp-package/1`) from PS1 and Saturn packages.
pub fn isPspPack(io: std.Io, allocator: std.mem.Allocator, dir_path: []const u8) bool {
    var dir = std.Io.Dir.cwd().openDir(io, dir_path, .{}) catch return false;
    defer dir.close(io);
    const bytes = dir.readFileAlloc(io, "manifest.zon", allocator, .limited(16 * 1024)) catch return false;
    defer allocator.free(bytes);
    return std.mem.indexOf(u8, bytes, pack_schema) != null;
}

pub const S2SummaryHeader = struct {
    packs_processed: usize = 0,
    screens_written: usize = 0,
    embedded_pngs_written: usize = 0,
    windows_written: usize = 0,
    font_glyphs: usize = 0,
    font_mapped_codepoints: usize = 0,
    players_processed: usize = 0,
    field_sheets_written: usize = 0,
    battle_sheets_written: usize = 0,
    player_portraits_written: usize = 0,
    ending_portraits_written: usize = 0,
    event_snapshots: usize = 0,
    text_files_written: usize = 0,
    text_lines: usize = 0,
    bgm_tracks_written: usize = 0,
    sfx_wavs_written: usize = 0,
    movies_written: usize = 0,
    omake_bgm_tracks: usize = 0,
    total_movies: usize = 0,
};

pub const S2PackHeader = struct {
    schema: []const u8,
    release: []const u8,
    disc_id: []const u8,
    disc_version: []const u8,
    title: []const u8,
    viewport: ViewportSpec,
    movement_directions: u8,
    opening_movie: []const u8,
    summary: S2SummaryHeader,
};

pub const S2ScreensManifest = struct {
    schema: []const u8,
    packs_processed: usize,
    screens_written: usize,
    embedded_pngs_written: usize,
    windows_written: usize,
};

pub const S2CharactersManifest = struct {
    schema: []const u8,
    players_processed: usize,
    field_sheets_written: usize,
    battle_sheets_written: usize,
};

pub const S2PortraitsManifest = struct {
    schema: []const u8,
    clut_source: []const u8,
    clut_count: usize,
    player_portraits: usize,
    ending_portraits: usize,
};

pub const S2SnapshotRecord = struct {
    index: usize,
    source: []const u8,
    bytes: usize,
    file: []const u8,
};

pub const S2GalleryManifest = struct {
    schema: []const u8,
    snapshot_size_bytes: usize,
    snapshots: []const S2SnapshotRecord,
};

pub const S2BootSession = struct {
    disc_id: []const u8,
    disc_version: []const u8,
    viewport_mode: viewport.Mode,
    movement_directions: u8,
    screens_written: usize,
    players_processed: usize,
    battle_sheets_written: usize,
    ending_portraits_written: usize,
    font_glyphs: usize,
    bgm_track_count: usize,
    sfx_wav_count: usize,
    gallery_sound_tracks: usize,
    gallery_movies: usize,
    gallery_snapshots: usize,
};

pub const S2Package = struct {
    arena: std.heap.ArenaAllocator,
    header: S2PackHeader,
    screens: S2ScreensManifest,
    font: FontManifest,
    characters: S2CharactersManifest,
    portraits: S2PortraitsManifest,
    gallery_manifest: S2GalleryManifest,
    bgm: BgmManifest,
    sfx: SfxManifest,

    pub fn deinit(self: *S2Package) void {
        self.arena.deinit();
        self.* = undefined;
    }

    pub fn bootNewGame(self: *const S2Package) !S2BootSession {
        if (self.characters.players_processed == 0 or self.font.glyph_count == 0) return error.EmptyPspS2Catalog;
        return .{
            .disc_id = self.header.disc_id,
            .disc_version = self.header.disc_version,
            .viewport_mode = viewport.Mode.fromSettings(self.header.viewport.widescreen, true),
            .movement_directions = self.header.movement_directions,
            .screens_written = self.screens.screens_written,
            .players_processed = self.characters.players_processed,
            .battle_sheets_written = self.characters.battle_sheets_written,
            .ending_portraits_written = self.portraits.ending_portraits,
            .font_glyphs = self.font.glyph_count,
            .bgm_track_count = self.bgm.tracks.len,
            .sfx_wav_count = self.sfx.wavs.len,
            .gallery_sound_tracks = self.header.summary.omake_bgm_tracks,
            .gallery_movies = self.header.summary.total_movies,
            .gallery_snapshots = self.gallery_manifest.snapshots.len,
        };
    }

    pub fn buildGalleryCatalog(self: *const S2Package, allocator: std.mem.Allocator) !struct {
        catalog: gallery.Catalog,
        movies: []gallery.MovieEntry,
        events: []gallery.EventEntry,
    } {
        const movies = try allocator.alloc(gallery.MovieEntry, 1);
        movies[0] = .{
            .id = "s2_opening",
            .path = self.header.opening_movie,
        };

        const events = try allocator.alloc(gallery.EventEntry, self.gallery_manifest.snapshots.len);
        for (self.gallery_manifest.snapshots, 0..) |snap, i| {
            events[i] = .{
                .index = @intCast(snap.index),
                .id = std.fs.path.stem(snap.file),
                .snapshot_path = snap.file,
            };
        }

        return .{
            .catalog = .{
                .sound_track_count = @intCast(@min(self.header.summary.omake_bgm_tracks, std.math.maxInt(u16))),
                .movies = movies,
                .events = events,
                .has_full_ending = self.portraits.ending_portraits > 0,
            },
            .movies = movies,
            .events = events,
        };
    }

    pub fn load(
        allocator: std.mem.Allocator,
        io: std.Io,
        dir: std.Io.Dir,
        verify_media: bool,
        diag: *Diagnostic,
    ) !S2Package {
        var arena = std.heap.ArenaAllocator.init(allocator);
        errdefer arena.deinit();
        const a = arena.allocator();

        const hdr_bytes = try readBounded(dir, io, a, "manifest.zon", 32 * 1024, diag);
        const header = (zon_load.parseWire(S2PackHeader, a, hdr_bytes, .{ .ignore_unknown_fields = true }) catch |e|
            return diag.record("manifest.zon", e)).value;
        if (!std.mem.eql(u8, header.schema, s2_pack_schema)) {
            return diag.record("manifest.zon", error.UnsupportedPspPackageSchema);
        }
        if (header.viewport.width != 480 or header.viewport.height != 272 or !header.viewport.widescreen) {
            return diag.record("manifest.zon", error.InvalidPspViewport);
        }
        if (header.movement_directions != 8) {
            return diag.record("manifest.zon", error.InvalidMovementDirections);
        }

        const scr_bytes = try readBounded(dir, io, a, "s2/screens/manifest.zon", 4 * 1024 * 1024, diag);
        const screens = (zon_load.parseWire(S2ScreensManifest, a, scr_bytes, .{ .ignore_unknown_fields = true }) catch |e|
            return diag.record("s2/screens/manifest.zon", e)).value;
        if (!std.mem.eql(u8, screens.schema, s2_screens_schema)) {
            return diag.record("s2/screens/manifest.zon", error.InvalidPspS2ScreensManifest);
        }

        const font_bytes = try readBounded(dir, io, a, "s2/font/manifest.zon", 2 * 1024 * 1024, diag);
        const font = (zon_load.parseWire(FontManifest, a, font_bytes, .{ .ignore_unknown_fields = true }) catch |e|
            return diag.record("s2/font/manifest.zon", e)).value;
        if (!std.mem.eql(u8, font.schema, s2_font_schema) or font.glyph_count == 0) {
            return diag.record("s2/font/manifest.zon", error.InvalidPspFontManifest);
        }
        if (verify_media) {
            try verifyPngIhdr(dir, io, font.atlas_file, font.atlas_width, font.atlas_height, diag);
        }

        const chr_bytes = try readBounded(dir, io, a, "s2/characters/manifest.zon", 4 * 1024 * 1024, diag);
        const characters = (zon_load.parseWire(S2CharactersManifest, a, chr_bytes, .{ .ignore_unknown_fields = true }) catch |e|
            return diag.record("s2/characters/manifest.zon", e)).value;
        if (!std.mem.eql(u8, characters.schema, s2_characters_schema) or characters.players_processed == 0) {
            return diag.record("s2/characters/manifest.zon", error.InvalidPspS2CharactersManifest);
        }

        const por_bytes = try readBounded(dir, io, a, "s2/portraits/manifest.zon", 4 * 1024 * 1024, diag);
        const portraits = (zon_load.parseWire(S2PortraitsManifest, a, por_bytes, .{ .ignore_unknown_fields = true }) catch |e|
            return diag.record("s2/portraits/manifest.zon", e)).value;
        if (!std.mem.eql(u8, portraits.schema, s2_portraits_schema)) {
            return diag.record("s2/portraits/manifest.zon", error.InvalidPspS2PortraitsManifest);
        }

        const gal_bytes = try readBounded(dir, io, a, "s2/gallery/manifest.zon", 128 * 1024, diag);
        const gal = (zon_load.parseWire(S2GalleryManifest, a, gal_bytes, .{ .ignore_unknown_fields = true }) catch |e|
            return diag.record("s2/gallery/manifest.zon", e)).value;
        if (!std.mem.eql(u8, gal.schema, s2_gallery_schema) or gal.snapshot_size_bytes != g2mem_snapshot_bytes) {
            return diag.record("s2/gallery/manifest.zon", error.InvalidPspGalleryManifest);
        }
        if (verify_media) {
            for (gal.snapshots) |snap| {
                const raw = try readBounded(dir, io, a, snap.file, g2mem_snapshot_bytes + 16, diag);
                if (raw.len != g2mem_snapshot_bytes) {
                    return diag.record(snap.file, error.InvalidPspSnapshotSize);
                }
            }
        }

        const bgm_bytes = try readBounded(dir, io, a, "bgm/manifest.zon", 4 * 1024 * 1024, diag);
        const bgm = (zon_load.parseWire(BgmManifest, a, bgm_bytes, .{ .ignore_unknown_fields = true }) catch |e|
            return diag.record("bgm/manifest.zon", e)).value;
        if (!std.mem.eql(u8, bgm.schema, bgm_schema)) {
            return diag.record("bgm/manifest.zon", error.InvalidPspBgmManifest);
        }
        if (verify_media and bgm.tracks.len > 0) {
            try verifyFilePrefix(dir, io, bgm.tracks[0].file, "RIFF", diag);
        }

        const sfx_bytes = try readBounded(dir, io, a, "sfx/manifest.zon", 16 * 1024 * 1024, diag);
        const sfx = (zon_load.parseWire(SfxManifest, a, sfx_bytes, .{ .ignore_unknown_fields = true }) catch |e|
            return diag.record("sfx/manifest.zon", e)).value;
        if (!std.mem.eql(u8, sfx.schema, sfx_schema)) {
            return diag.record("sfx/manifest.zon", error.InvalidPspSfxManifest);
        }
        if (verify_media and sfx.wavs.len > 0) {
            try verifyFilePrefix(dir, io, sfx.wavs[0].file, "RIFF", diag);
        }

        return .{
            .arena = arena,
            .header = header,
            .screens = screens,
            .font = font,
            .characters = characters,
            .portraits = portraits,
            .gallery_manifest = gal,
            .bgm = bgm,
            .sfx = sfx,
        };
    }
};

/// Fast probe to distinguish a standalone PSP *Genso Suikoden II* content package
/// (`manifest.zon` with `suikoden2-psp-package/1`) from S1, PS1, and Saturn packages.
pub fn isPspS2Pack(io: std.Io, allocator: std.mem.Allocator, dir_path: []const u8) bool {
    var dir = std.Io.Dir.cwd().openDir(io, dir_path, .{}) catch return false;
    defer dir.close(io);
    const bytes = dir.readFileAlloc(io, "manifest.zon", allocator, .limited(16 * 1024)) catch return false;
    defer allocator.free(bytes);
    return std.mem.indexOf(u8, bytes, s2_pack_schema) != null;
}

fn loadGraphicsManifest(
    dir: std.Io.Dir,
    io: std.Io,
    allocator: std.mem.Allocator,
    path: []const u8,
    expected_category: []const u8,
    verify_media: bool,
    diag: *Diagnostic,
) !GraphicsManifest {
    const bytes = try readBounded(dir, io, allocator, path, 8 * 1024 * 1024, diag);
    const doc = (zon_load.parseWire(GraphicsManifest, allocator, bytes, .{ .ignore_unknown_fields = true }) catch |e|
        return diag.record(path, e)).value;
    if (!std.mem.eql(u8, doc.schema, graphics_schema) or !std.mem.eql(u8, doc.category, expected_category)) {
        return diag.record(path, error.InvalidPspGraphicsManifest);
    }
    if (verify_media and doc.images.len > 0) {
        const first = doc.images[0];
        try verifyPngIhdr(dir, io, first.file, first.width, first.height, diag);
        const last = doc.images[doc.images.len - 1];
        try verifyPngIhdr(dir, io, last.file, last.width, last.height, diag);
    }
    return doc;
}

fn readBounded(dir: std.Io.Dir, io: std.Io, allocator: std.mem.Allocator, path: []const u8, limit: usize, diag: *Diagnostic) ![]u8 {
    return dir.readFileAlloc(io, path, allocator, .limited(limit)) catch |err| return diag.record(path, err);
}

fn verifyFilePrefix(dir: std.Io.Dir, io: std.Io, path: []const u8, prefix: []const u8, diag: *Diagnostic) !void {
    const file = dir.openFile(io, path, .{ .mode = .read_only }) catch |e| return diag.record(path, e);
    defer file.close(io);
    var hdr: [16]u8 = undefined;
    const n = file.readPositionalAll(io, hdr[0..prefix.len], 0) catch |e| return diag.record(path, e);
    if (n != prefix.len or !std.mem.eql(u8, hdr[0..prefix.len], prefix)) {
        return diag.record(path, error.InvalidMediaHeader);
    }
}

fn verifyPngIhdr(dir: std.Io.Dir, io: std.Io, path: []const u8, expected_w: u32, expected_h: u32, diag: *Diagnostic) !void {
    const file = dir.openFile(io, path, .{ .mode = .read_only }) catch |e| return diag.record(path, e);
    defer file.close(io);
    var hdr: [24]u8 = undefined;
    const n = file.readPositionalAll(io, &hdr, 0) catch |e| return diag.record(path, e);
    if (n != hdr.len or !std.mem.eql(u8, hdr[0..8], "\x89PNG\r\n\x1a\n") or !std.mem.eql(u8, hdr[12..16], "IHDR")) {
        return diag.record(path, error.InvalidPngHeader);
    }
    const w = std.mem.readInt(u32, hdr[16..20], .big);
    const h = std.mem.readInt(u32, hdr[20..24], .big);
    if (w != expected_w or h != expected_h) {
        return diag.record(path, error.PngDimensionMismatch);
    }
}

fn writeMinimalPngHeader(io: std.Io, dir: std.Io.Dir, path: []const u8, w: u32, h: u32) !void {
    var hdr: [24]u8 = undefined;
    @memcpy(hdr[0..8], "\x89PNG\r\n\x1a\n");
    std.mem.writeInt(u32, hdr[8..12], 13, .big);
    @memcpy(hdr[12..16], "IHDR");
    std.mem.writeInt(u32, hdr[16..20], w, .big);
    std.mem.writeInt(u32, hdr[20..24], h, .big);
    try dir.writeFile(io, .{ .sub_path = path, .data = &hdr });
}

test "psp_package loads, validates, and boots a standalone suikoden-psp-package/1 tree" {
    const io = std.testing.io;
    const allocator = std.testing.allocator;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    for ([_][]const u8{
        "tables",
        "events",
        "rooms/va1",
        "portraits",
        "characters",
        "screens",
        "bgm/bgm1",
        "sfx",
        "gallery/event_snapshots",
    }) |sub| {
        try tmp.dir.createDirPath(io, sub);
    }

    try tmp.dir.writeFile(io, .{
        .sub_path = "manifest.zon",
        .data =
        \\.{
        \\    .schema = "suikoden-psp-package/1",
        \\    .release = "gensou_suikoden_1_2_jp",
        \\    .disc_id = "ULJM05086",
        \\    .disc_version = "2.00",
        \\    .title = "Genso Suikoden I & II",
        \\    .viewport = .{ .width = 480, .height = 272, .widescreen = true },
        \\    .movement_directions = 8,
        \\    .summary = .{ .overlays_verified = 8, .event_rooms = 1, .total_actors = 5, .vb6_inn_verified = true },
        \\}
        ,
    });
    try tmp.dir.writeFile(io, .{
        .sub_path = "tables/mwo3_manifest.zon",
        .data =
        \\.{
        \\    .schema = "suikoden-psp-tables/1",
        \\    .boot_elf = .{ .entry_va = 1, .phoff = 52, .phnum = 54, .shoff = 100, .shnum = 132, .load_vaddr = 1, .load_filesz = 1, .load_memsz = 1 },
        \\    .overlays = .{ .{ .path = "PSP_GAME/USRDIR/g1_data.bin", .name = "g1_data.bin", .overlay_id = 40, .load_va = 1, .img_size = 10, .reloc_size = 4, .bss_size = 0 } },
        \\}
        ,
    });
    try tmp.dir.writeFile(io, .{
        .sub_path = "tables/s1_catalog.zon",
        .data =
        \\.{
        \\    .schema = "suikoden-psp-s1-catalog/1",
        \\    .vb6_inn_price_per_member = 100,
        \\    .characters = .{ "Tir", "Viktor" },
        \\    .items = .{ "Medicine" },
        \\    .runes = .{ "Fire" },
        \\}
        ,
    });
    try tmp.dir.writeFile(io, .{
        .sub_path = "events/manifest.zon",
        .data =
        \\.{
        \\    .schema = "suikoden-psp-events/1",
        \\    .engine = "village_work",
        \\    .areas_processed = 1,
        \\    .total_actors = 5,
        \\    .vb6_inn_parity = true,
        \\    .rooms = .{ .{ .area = "va1", .slot = 0, .room_id = 0, .actor_count = 5, .flags = 0, .text_indices = 1, .script_bytes = 38 } },
        \\}
        ,
    });
    try tmp.dir.writeFile(io, .{
        .sub_path = "rooms/manifest.zon",
        .data =
        \\.{
        \\    .schema = "suikoden-psp-rooms/1",
        \\    .areas_processed = 1,
        \\    .rooms = .{ .{ .area = "va1", .room_chunk = 0, .tiles_w = 30, .tiles_h = 20, .width_px = 480, .height_px = 320, .file = "rooms/va1/room_00.png" } },
        \\}
        ,
    });
    try writeMinimalPngHeader(io, tmp.dir, "rooms/va1/room_00.png", 480, 320);

    try tmp.dir.writeFile(io, .{
        .sub_path = "portraits/manifest.zon",
        .data =
        \\.{
        \\    .schema = "suikoden-psp-graphics/1",
        \\    .category = "portraits",
        \\    .count = 1,
        \\    .images = .{ .{ .source = "gsd1/g1_main.bin", .index = 0, .width = 64, .height = 64, .file = "portraits/main_000.png" } },
        \\}
        ,
    });
    try writeMinimalPngHeader(io, tmp.dir, "portraits/main_000.png", 64, 64);

    try tmp.dir.writeFile(io, .{
        .sub_path = "characters/manifest.zon",
        .data =
        \\.{
        \\    .schema = "suikoden-psp-graphics/1",
        \\    .category = "characters",
        \\    .count = 1,
        \\    .images = .{ .{ .source = "gsd1/v_shu.bin", .index = 0, .width = 128, .height = 128, .file = "characters/v_shu_field.png" } },
        \\}
        ,
    });
    try writeMinimalPngHeader(io, tmp.dir, "characters/v_shu_field.png", 128, 128);

    try tmp.dir.writeFile(io, .{
        .sub_path = "screens/manifest.zon",
        .data =
        \\.{
        \\    .schema = "suikoden-psp-graphics/1",
        \\    .category = "screens",
        \\    .count = 1,
        \\    .images = .{ .{ .source = "gsd1/omake.bin", .index = 0, .width = 480, .height = 272, .file = "screens/omake_000.png" } },
        \\}
        ,
    });
    try writeMinimalPngHeader(io, tmp.dir, "screens/omake_000.png", 480, 272);

    try tmp.dir.writeFile(io, .{
        .sub_path = "bgm/manifest.zon",
        .data =
        \\.{
        \\    .schema = "suikoden-psp-bgm/1",
        \\    .format = "riff-wave-atrac3plus",
        \\    .tracks = .{ .{ .bank = "bgm1", .index = 0, .bytes = 16, .file = "bgm/bgm1/track_000.at3" } },
        \\}
        ,
    });
    try tmp.dir.writeFile(io, .{ .sub_path = "bgm/bgm1/track_000.at3", .data = "RIFF\x00\x00\x00\x00WAVEfmt " });

    try tmp.dir.createDirPath(io, "sfx/menu");
    try tmp.dir.writeFile(io, .{
        .sub_path = "sfx/manifest.zon",
        .data =
        \\.{
        \\    .schema = "suikoden-psp-sfx/1",
        \\    .codec = "pphd-sony-spu-adpcm",
        \\    .wavs = .{ .{ .bank = "menu", .subbank = 0, .slot = 1, .sample_rate = 44100, .frames = 1456, .file = "sfx/menu/bank_000_slot_01.wav" } },
        \\}
        ,
    });
    try tmp.dir.writeFile(io, .{ .sub_path = "sfx/menu/bank_000_slot_01.wav", .data = "RIFF\x00\x00\x00\x00WAVEfmt " });

    try tmp.dir.writeFile(io, .{
        .sub_path = "gallery/manifest.zon",
        .data =
        \\.{
        \\    .schema = "suikoden-psp-gallery/1",
        \\    .modes = .{ "sound_mode", "movie_viewer", "event_viewer", "ending_viewer", "staff_roll" },
        \\    .omake_menu_screen = "screens/omake_000.png",
        \\    .sound_mode_tracks = 163,
        \\    .movie_count = 17,
        \\    .opening_saturn_movie = "movies/g1ss1998_bl.pmf",
        \\    .event_snapshots = .{ "gallery/event_snapshots/g1mem_000.state" },
        \\}
        ,
    });
    var snap_buf: [g1mem_snapshot_bytes]u8 = @splat(0);
    try tmp.dir.writeFile(io, .{ .sub_path = "gallery/event_snapshots/g1mem_000.state", .data = &snap_buf });

    var diag: Diagnostic = .{};
    var pkg = try Package.load(allocator, io, tmp.dir, true, &diag);
    defer pkg.deinit();

    const session = try pkg.bootNewGame();
    try std.testing.expectEqualStrings("ULJM05086", session.disc_id);
    try std.testing.expectEqual(viewport.Mode.psp_widescreen, session.viewport_mode);
    try std.testing.expectEqual(@as(u8, 8), session.movement_directions);
    try std.testing.expectEqual(@as(u16, 100), session.vb6_inn_price);
    try std.testing.expectEqual(@as(usize, 163), session.gallery_sound_tracks);

    const gcat = try pkg.buildGalleryCatalog(allocator);
    defer allocator.free(gcat.movies);
    defer allocator.free(gcat.events);
    try std.testing.expectEqual(@as(u16, 163), gcat.catalog.sound_track_count);
    try std.testing.expectEqual(@as(usize, 1), gcat.catalog.events.len);

    // Tamper check: truncating a snapshot must fail loudly.
    try tmp.dir.writeFile(io, .{ .sub_path = "gallery/event_snapshots/g1mem_000.state", .data = "short" });
    var bad_diag: Diagnostic = .{};
    try std.testing.expectError(error.InvalidPspSnapshotSize, Package.load(allocator, io, tmp.dir, true, &bad_diag));
}

test "psp_package loads, validates, and boots a standalone suikoden2-psp-package/1 tree" {
    const io = std.testing.io;
    const allocator = std.testing.allocator;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    for ([_][]const u8{
        "s2/screens",
        "s2/font",
        "s2/characters",
        "s2/portraits",
        "s2/gallery/event_snapshots",
        "bgm/bgm2",
        "sfx/se2",
    }) |sub| {
        try tmp.dir.createDirPath(io, sub);
    }

    try tmp.dir.writeFile(io, .{
        .sub_path = "manifest.zon",
        .data =
        \\.{
        \\    .schema = "suikoden2-psp-package/1",
        \\    .release = "gensou_suikoden_1_2_jp",
        \\    .disc_id = "ULJM05086",
        \\    .disc_version = "2.00",
        \\    .title = "Genso Suikoden I & II",
        \\    .viewport = .{ .width = 480, .height = 272, .widescreen = true },
        \\    .movement_directions = 8,
        \\    .opening_movie = "movies/op0731.pmf",
        \\    .summary = .{ .packs_processed = 53, .screens_written = 53, .font_glyphs = 1879, .players_processed = 111, .bgm_tracks_written = 148, .sfx_wavs_written = 2616, .omake_bgm_tracks = 163, .total_movies = 17, .event_snapshots = 1 },
        \\}
        ,
    });
    try tmp.dir.writeFile(io, .{
        .sub_path = "s2/screens/manifest.zon",
        .data =
        \\.{ .schema = "suikoden2-psp-screens/1", .packs_processed = 53, .screens_written = 53, .embedded_pngs_written = 2, .windows_written = 8 }
        ,
    });
    try tmp.dir.writeFile(io, .{
        .sub_path = "s2/font/manifest.zon",
        .data =
        \\.{ .schema = "suikoden2-psp-font/1", .glyph_dim = 16, .glyph_count = 1879, .mapped_codepoints = 1879, .atlas_file = "s2/font/psp_s2_jpn_atlas.png", .atlas_width = 512, .atlas_height = 512 }
        ,
    });
    try writeMinimalPngHeader(io, tmp.dir, "s2/font/psp_s2_jpn_atlas.png", 512, 512);
    try tmp.dir.writeFile(io, .{
        .sub_path = "s2/characters/manifest.zon",
        .data =
        \\.{ .schema = "suikoden2-psp-characters/1", .players_processed = 111, .field_sheets_written = 111, .battle_sheets_written = 83 }
        ,
    });
    try tmp.dir.writeFile(io, .{
        .sub_path = "s2/portraits/manifest.zon",
        .data =
        \\.{ .schema = "suikoden2-psp-portraits/1", .clut_source = "gsd2/main.bin#sec2.slot4", .clut_count = 73, .player_portraits = 111, .ending_portraits = 117 }
        ,
    });
    try tmp.dir.writeFile(io, .{
        .sub_path = "s2/gallery/manifest.zon",
        .data =
        \\.{
        \\    .schema = "suikoden2-psp-gallery/1",
        \\    .snapshot_size_bytes = 0x4CFC,
        \\    .snapshots = .{ .{ .index = 0, .source = "g2mem_000.bin", .bytes = 0x4CFC, .file = "s2/gallery/event_snapshots/g2mem_000.state" } },
        \\}
        ,
    });
    var snap_buf: [g2mem_snapshot_bytes]u8 = @splat(0);
    try tmp.dir.writeFile(io, .{ .sub_path = "s2/gallery/event_snapshots/g2mem_000.state", .data = &snap_buf });
    try tmp.dir.writeFile(io, .{
        .sub_path = "bgm/manifest.zon",
        .data =
        \\.{ .schema = "suikoden-psp-bgm/1", .format = "riff-wave-atrac3plus", .tracks = .{ .{ .bank = "bgm2", .index = 0, .bytes = 16, .file = "bgm/bgm2/track_000.at3" } } }
        ,
    });
    try tmp.dir.writeFile(io, .{ .sub_path = "bgm/bgm2/track_000.at3", .data = "RIFF\x00\x00\x00\x00WAVEfmt " });
    try tmp.dir.writeFile(io, .{
        .sub_path = "sfx/manifest.zon",
        .data =
        \\.{ .schema = "suikoden-psp-sfx/1", .codec = "pphd-sony-spu-adpcm", .wavs = .{ .{ .bank = "se2", .subbank = 0, .slot = 0, .sample_rate = 44100, .frames = 1456, .file = "sfx/se2/bank_000_slot_00.wav" } } }
        ,
    });
    try tmp.dir.writeFile(io, .{ .sub_path = "sfx/se2/bank_000_slot_00.wav", .data = "RIFF\x00\x00\x00\x00WAVEfmt " });

    var diag: Diagnostic = .{};
    var pkg = try S2Package.load(allocator, io, tmp.dir, true, &diag);
    defer pkg.deinit();

    const session = try pkg.bootNewGame();
    try std.testing.expectEqualStrings("ULJM05086", session.disc_id);
    try std.testing.expectEqual(viewport.Mode.psp_widescreen, session.viewport_mode);
    try std.testing.expectEqual(@as(usize, 111), session.players_processed);
    try std.testing.expectEqual(@as(usize, 1879), session.font_glyphs);

    const gcat = try pkg.buildGalleryCatalog(allocator);
    defer allocator.free(gcat.movies);
    defer allocator.free(gcat.events);
    try std.testing.expectEqualStrings("s2_opening", gcat.movies[0].id);
    try std.testing.expectEqualStrings("movies/op0731.pmf", gcat.movies[0].path);
    try std.testing.expectEqual(@as(usize, 1), gcat.catalog.events.len);
}
