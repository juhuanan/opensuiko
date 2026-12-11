A WIP port of suikoden 1.1 NA to zig

## Regional and platform coverage

| Title and source | Verified in the release compiler | Remaining work |
| --- | --- | --- |
| Suikoden I, PS1 North America 1.1, North America 1.0, Asia, Europe (English) and PAL fan translations (German 1.00, Spanish 0.8, French 1.2) | Each retail release (`SLUS_002.92`, `SCPS_451.84`, `SLES_005.27`) and all three verified PAL fan translations compile standalone through `canonical-native-candidate` with all 586 field rooms, pass `--check-content` and `--war-check`, and complete the continuous New Game replay through full- and partial-roster credits. Localized PAL builds also auto-emit 80 native executable UI/title/stat/overload/menu/battle/duel/war labels to `field/localization.zon`. | Other fan patches need separate encoding, font and gameplay verification. |
| Suikoden I, PS1 Japan (PlayStation the Best `SLPM_860.17` and original 1995 `SLPS_000.97`) | Both Japanese retail pressings compile standalone through `canonical-native-candidate` with all 586 field rooms, Japanese text, font, 77 native executable UI labels (`field/localization.zon`), items, services, battles, duels, wars and media, pass `--check-content` and `--war-check`, and complete the continuous New Game replay through full- and partial-roster credits. The two-disc NA-base field overlay pack (`japanese-field-package`) also binds 5,206 of 5,298 base texts in 390 rooms. | Optional hero/castle multi-byte UTF-8 name entry (currently bounded by the shared 8-byte name buffer). |
| Suikoden II, PS1 | Seven boot fingerprints. North America (`SLUS_009.58`) has extraction support. Europe/English, France, Germany, Spain and Italy boot `SLES_024.42` through `SLES_024.46` respectively. Japanese Rev 1 boots `SLPM_861.68`. | The five PAL editions and Japanese Rev 1 support identification. Their campaign tables and localized dialogue still need qualification. |
| Suikoden I, Windows | Japanese, Traditional Chinese and Korean world packages each expose 359 rooms and ten world maps. Japanese and Chinese openings use Microsoft Video 1 (1,692 frames). Korean uses Cinepak (1,661 frames) and stereo PCM at 22,050 Hz. | Room connectivity and limited event coverage leave campaign progression open. |
| Suikoden I, Saturn Japan | The package exposes 942 rooms, 177 monsters, 58 encounters and nine wars. The opening exports 1,855 frames at 15 fps with stereo PCM at 44,100 Hz. | The generated room chain and palace event placeholder still need source-driven transitions and events. |
| Suikoden I & II, PSP Japan (`ULJM-05086` v2.00) | `compile-psp` identifies `PARAM.SFO`/`UMD_DATA.BIN`, verifies all 226 `gsd1.bin` + 720 `gsd2.bin` GZIP members, parses `BOOT.BIN` ELF32 and all 8 S1 CodeWarrior `MWo3` overlays (`tables/s1_catalog.zon`: 108 characters, 179 items, 48 runes, `vb6.bin` inn price 100), extracts all 543 `VILLAGE_WORK` event rooms / 4,393 actors (with exact PS1 `vb6.bin` innkeeper bytecode parity), renders PSP widescreen rooms (`r[6]` stride, 611 rooms across 88 areas) + area NPC sheets, 314 playable-character battle/field/portrait sheets (78 characters), 208 portraits, 53 widescreen 480x272 screens/stone/window sheets, 11 world minimaps, 66 UI/minigame sheets, the 1,879-glyph 16x16 PSP Japanese font atlas (`gsd1_font_jpn_all.bin`), 18 duel sheets, 1,043 war PNGs, UTF-8 dialogue (89 S1 / 255 S2 files), ATRAC3+ BGM (79 S1 / 148 S2 / 163 Omake tracks, optional `--wav` FFmpeg transcode), decoded `PPHD` ADPCM SFX WAVs (306 menu+S1 / 2,616 S2), 4 `g1mem_000..003` Event Viewer `0x1C00` state snapshots, and 17 `PSMF` movies (optional `--decode-frames` SJV1 export) into a `suikoden-psp-package/1` bundle. Shared engine modules (`viewport.zig`, `clear_data.zig`, `gallery.zig`, `settings.zig`, `menu/settings.zig`, `menu_view.zig`) add an opt-in 16:9/PSP widescreen viewport toggle (`Aspect`), persistent Clear-Data carryover saves (`clear_data.zon`), and the 5-mode Omake/Gallery state machine. | Live `journey/` loop hookup for PSP packages and Suikoden II PSP visual packs remain open until Suikoden II PS1 settles. |

Use `make inspect-disc DISC="…"` for Suikoden I PS1. For Suikoden II use the existing `compile-s2` build step with `inspect <disc.bin|iso>`. Its report includes the boot digest, catalog file count and whether an extraction layout is verified. For a Windows opening use `compile-pc` with `extract-movie <disc.iso> <private-output-dir>`. For PSP *Genso Suikoden I & II* (`ULJM-05086`) use `compile-psp` with `inspect`, `verify`, `unpack-gsd1`/`unpack-gsd2`, `extract-tables`, `extract-events`, `extract-rooms`, `extract-npcs`, `extract-characters`, `extract-world`, `extract-minigames`, `extract-font`, `extract-bgm [--wav]`, `extract-movies [--decode-frames]`, `compile-package`, or `extract-all <disc.iso> <private-output-dir> [--area=<va1.bin>] [--with-movies]`. The Korean, Saturn, and optional PSP `--wav`/`--decode-frames` importers require FFmpeg.

### Installing a standalone Japanese campaign or field pack

Both Japan 1.1 (`SLPM_860.17`, PlayStation the Best) and original 1995 Japan (`SLPS_000.97`) build a complete standalone campaign package directly from the Japanese BIN with no North American files required:

```sh
make canonical-native-candidate DISC="/path/to/Japan 1.1.bin" \
    CANONICAL_NATIVE_OUT=kit/work/scratch/japan-standalone
```

The standalone build compiles all 586 field rooms (`field_events.zon` SHA-256 `6eb30ae2f0c19b6d3a9fe7867f1d0f52bea4bfbbf8a6da4225f203ecefc15358` on `SLPM_860.17` and `ffcd31ea0856ee71e25a65aa1c7a03f443dea8a38d94ed2b13683b5f95fc9a2b` on `SLPS_000.97`), Japanese UTF-8 dialogue, font glyphs (736 UI glyphs, zero missing across all 77 auto-emitted executable UI labels in `field/localization.zon`), all 78 party seeds (using the Japanese 8-byte `DATA/04_PLAY/*.BIN` name layout), 179 item/equipment/rune/service records, all three duels, wars, battles, UI, room art and movie sequences. Both `SLPM_860.17` and `SLPS_000.97` pass `--check-content`, `--war-check`, and the continuous New Game replay through both full- and partial-roster credits. Item 111 (Old Book Vol. 6) retains its Japanese stored price of 0 (97 in NA). Original 1995 Japan (`SLPS_000.97`) preserves its 1,024-entry quarter-wave sine table, earlier sound-spell phase timing, 3-option headquarters party menu, black-backdrop title logo composition, and the `VA3.BIN` room 1 `0x3B` party-order quirk handled by `MAIN.EXE`'s `party_count`-bounded loop.

Asia (`SCPS_451.84`) likewise compiles standalone through `canonical-native-candidate` with all 586 field rooms (`field_events.zon` SHA-256 `bf9892b3f58266080d3ac41a254b764306781119ff33e669d5573bda2736f6ea`) and passes the continuous New Game replay through both endings.

To export native executable UI labels (`BOOT`, `MAIN.EXE`, `AZUKARI.BIN`, `PAN_TEO.BIN`, `WAR_GARA.BIN`) separately for an existing localized standalone package, run `compile-field -- --export-ui-labels <battle/field_events.zon> <field/localization.zon>` (`canonical-native-candidate` emits `field/localization.zon` automatically for localized discs while leaving English packages untouched).

To instead install Japanese dialogue on top of an existing NA 1.1 campaign package, `make japanese-field-package DISC="Japan 1.1.bin" CANONICAL_CONTENT=path/to/package` writes a private overlay directory using the [binding index](kit/data/catalogs/japan_field_bindings.zon). That overlay binds 5,206 of 5,298 base texts (226 of 242 choice prompts); the remaining 92 entries retain English and are exercised headlessly by the [Japanese package playback test](game/tests/canonical_localization.zig).

### PS1 fan patches and language packs

In the multi-platform checkout, `make inspect-disc DISC=original.bin PATCH=translation.xdelta` applies a supplied patch to a temporary private image. Set `XDELTA3` to the decoder path if `xdelta3` is outside PATH. The same target accepts BIN patches in PPF 1–3 format and the seven released file-scoped Pyriell NAV10 PPF40 patches. A pre-patched image uses `make inspect-disc DISC=translated.bin ALLOW_PATCHED_DISC=1`. Inspection checks the boot filename, the new-game state copy, the party table reference and the room loader. The receipt records the actual executable hashes and the complete image hash. Each package producer checks the layout it consumes. Gameplay fixes written as PS1 machine code need a corresponding native behavior change.

Version 2 authored packs use the same `field/localization.zon` location and base field digest as field-only translations. An entry such as `.{ .domain = .item, .key = "medicine", .text = "Medizin" }` changes the displayed inventory name. Supported domains are `menu`, `item`, `rune`, `character`, `duel` and `war`. Pause commands use command IDs, other static menu captions use their original wording, items use catalogue IDs, runes and party members use game IDs, and duel cues and war prose use their base strings. The player-entered hero name takes precedence. Entries can accompany field `rooms` and custom `font` cells in a single `suikoden-translation/2` file. A missing entry displays the base text.

To export an item-name pack from the Twisted Phoenix German PAL patch, point `CANONICAL_CONTENT` at a private copy of the clean NA 1.1 package.

```sh
make export-item-translation DISC=original-pal.bin PATCH=translation.xdelta \
    CHARMAP=kit/data/charmaps/german-twisted-phoenix.zon \
    CANONICAL_CONTENT=kit/work/scratch/my-package \
    TRANSLATION_OUT=kit/work/scratch/my-package/field/localization.zon
```

The exporter reads 179 item slots. Each preset pins the two patched executables and samples its extra glyph cells from the boot font.

| Preset in `kit/data/charmaps/` | Verified input for item text |
|---|---|
| `german-twisted-phoenix.zon` | The German 1.00 xdelta on PAL. The decoder expands the patch's phrase dictionary and exports eight additional glyphs. |
| `spanish-foldo-0.8.zon` | foldo's Spanish 0.8 xdelta on PAL, with ten additional glyphs and the second alphabet used by field dialogue. |
| `french-chaos-romhack-1.2.zon` | The PAL image after applying Chaos Romhack's French 1.2 patches (all 115 IPS files in `kit/data/catalogs/french_1_2_patch_sources.txt`), with five additional glyphs. Pass the published ZIP or `Suikoden_v1.2.paq` with `PATCH` and the original European BIN for `inspect-disc`, `canonical-native-candidate`, `export-item-translation` or `export-translation`, or select a pre-patched BIN with `ALLOW_PATCHED_DISC=1`. |

The Japanese PlayStation the Best disc supplies its own item decoder and font when selected without a charmap. Further fan-patch presets require the corresponding disc encoding and font evidence. This export covers inventory names. The item's other behavior comes from the base campaign.

All three verified PAL fan translations—German 1.00 (Twisted Phoenix), Spanish 0.8 (foldo) and French 1.2 (Chaos Romhack)—compile standalone directly through `canonical-native-candidate` with all 586 field rooms, localized items, services, duels, wars, UI and custom glyphs, and pass the continuous New Game replay through full- and partial-roster credits:

```sh
make canonical-native-candidate DISC=original-pal.bin PATCH=translation.xdelta \
    CANONICAL_NATIVE_OUT=kit/work/scratch/my-pal-standalone
```

For French 1.2, pass `PATCH=french-1.2.zip` (or `PATCH=Suikoden_v1.2.paq`) with the clean European BIN, or point `DISC` at a pre-patched BIN with `ALLOW_PATCHED_DISC=1`. Each localized standalone PAL build also auto-emits 80 native executable UI labels to `field/localization.zon` with full `ui.zon` glyph coverage (including the German `SLES_005.27` 16-entry boot DTE table at `0x800562BC`) and passes `--check-content` and `--war-check`. Verified standalone `battle/field_events.zon` SHA-256 digests: clean Europe `7df113b41adab783d2173c66c322374d259fdadacefaffa1f3c97f1c6a175eb9`, Asia `bf9892b3f58266080d3ac41a254b764306781119ff33e669d5573bda2736f6ea`, German 1.00 `bd647bb2e37acb5bab26c46170715a83d1fcc2c7052fbb5f2173a809b50c014a`, Spanish 0.8 `10f2f1031ed0c16f5a450dafed495e1e8d5d8451dca3e8836d1276187baf59e7`, French 1.2 `d539b385021cf450a399b0be7f41f8296558f66b2c4e17c4f86497b4c8684c0c`.

To instead export a portable `field/localization.zon` language pack on top of a clean European or US 1.1 package:

```sh
make canonical-native-candidate DISC=original-pal.bin CANONICAL_NATIVE_OUT=kit/work/scratch/my-pal-package
make export-translation DISC=original-pal.bin PATCH=translation.xdelta \
    CHARMAP=kit/data/charmaps/spanish-foldo-0.8.zon TRANSLATION_REFERENCE=original-pal.bin \
    CANONICAL_CONTENT=kit/work/scratch/my-pal-package \
    TRANSLATION_OUT=kit/work/scratch/my-pal-package/field/localization.zon
```

To export a pack for players who have the US 1.1 campaign, use a clean US 1.1 disc and its field packet as the reference. The exporter follows matching actor scripts and requires the source controls, player-name substitutions and choice rows to agree. The recipient needs only the matching installed campaign and the resulting ZON file at `field/localization.zon`.

```sh
make export-translation DISC=translated-pal.bin ALLOW_PATCHED_DISC=1 \
    CHARMAP=kit/data/charmaps/spanish-foldo-0.8.zon \
    TRANSLATION_REFERENCE="disc/Suikoden (v1.1).bin" \
    CANONICAL_CONTENT=path/to/clean-package \
    TRANSLATION_OUT=kit/work/scratch/spanish.zon
```

The release campaign has 5,298 field texts. This exporter recovered 3,045 Spanish texts in 282 rooms, 2,434 German texts in 276 rooms and 1,829 French texts in 197 rooms. Each export also includes the 179 inventory names. The European and US 1.1 packs have edition-specific base hashes and identical exported text and glyphs for each tested patch. Rooms and labels absent from a pack use the installed campaign's wording. Translators can add those entries and the other supported label domains by hand.

### Authoring a field translation

Journey checks `field/localization.zon` for an authored translation and falls back to `field/japanese-dialogue.zon` when the authored file is absent. An invalid authored file reports its own path. The Japanese compiler continues to produce its disc-derived format with glyph and text provenance.

Set `field_sha256` to the SHA-256 of the exact `battle/field_events.zon` in the base package. Copy the room and text IDs from that same packet. Each string in `runs` replaces one consecutive sequence of glyph tokens. A line break, page turn, timing change or live substitution separates two sequences. Journey keeps those controls and applies the translation only to the named texts. This also preserves choice rows. For example, a synthetic two-row prompt could use this structure.

```zig
.{
    .schema = "suikoden-field-translation/1",
    .field_sha256 = "<base packet SHA-256>",
    .rooms = .{.{
        .id = "example_room",
        .texts = .{.{ .id = "example_choice", .runs = .{ "Lire", "Fermer" } }},
    }},
}
```

The base font supplies its existing glyphs. To add a character, include a `font` entry with its single UTF-8 code point and two arrays, `ink` and `shadow`. Each array has twelve 12-bit row masks, with bit zero at the left. Journey checks glyph coverage during package load. The pack bytes participate in the localized dialogue and room checkpoint identities.
