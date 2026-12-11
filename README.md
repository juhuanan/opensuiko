A WIP port of suikoden 1.1 NA to zig

## Regional and platform coverage

| Title and source | Verified in the release compiler | Remaining work |
| --- | --- | --- |
| Suikoden I, PS1 North America 1.1, North America 1.0 and Europe (English) | Each retail release compiles all 586 field rooms. Clean NA 1.0 and Europe each complete the continuous New Game replay through full- and partial-roster credits. | Fan patches need separate verification for changes to gameplay. |
| Suikoden I, PS1 Japan, PlayStation the Best | `SLPM_860.17` identifies Japan 1.1. Its private pack binds 5,206 of 5,298 base texts in 390 rooms and includes 179 item names. Its 78-member native starting party, growth and experience tables extract from the Japanese disc. | 92 texts retain their base reading. Item-use rules, room assets and the field program still gate a fresh campaign. |
| Suikoden I, PS1 original Japan and Asia | `SLPS_000.97` and `SCPS_451.84` have distinct boot and MAIN fingerprints. Inn compilation yields the same rules as Japan 1.1 and North America 1.1 respectively, including the 100-bit price per party member. | Both editions require separate executable layout qualification for the campaign. |
| Suikoden II, PS1 | Seven boot fingerprints. North America (`SLUS_009.58`) has extraction support. Europe/English, France, Germany, Spain and Italy boot `SLES_024.42` through `SLES_024.46` respectively. Japanese Rev 1 boots `SLPM_861.68`. | The five PAL editions and Japanese Rev 1 support identification. Their campaign tables and localized dialogue still need qualification. |
| Suikoden I, Windows | Japanese, Traditional Chinese and Korean world packages each expose 359 rooms and ten world maps. Japanese and Chinese openings use Microsoft Video 1 (1,692 frames). Korean uses Cinepak (1,661 frames) and stereo PCM at 22,050 Hz. | Room connectivity and limited event coverage leave campaign progression open. |
| Suikoden I, Saturn Japan | The package exposes 942 rooms, 177 monsters, 58 encounters and nine wars. The opening exports 1,855 frames at 15 fps with stereo PCM at 44,100 Hz. | The generated room chain and palace event placeholder still need source-driven transitions and events. |

Use `make inspect-disc DISC="…"` for Suikoden I PS1. For Suikoden II use the existing `compile-s2` build step with `inspect <disc.bin|iso>`. Its report includes the boot digest, catalog file count and whether an extraction layout is verified. For a Windows opening use `compile-pc` with `extract-movie <disc.iso> <private-output-dir>`. The Korean and Saturn movie importers require FFmpeg.

### Installing the Japanese field and inventory pack

With an existing NA 1.1 campaign package, `make japanese-field-package DISC="Japan 1.1.bin" CANONICAL_CONTENT=path/to/package` installs the language from the Japanese PlayStation the Best disc. The target prints the new private package directory. The [binding index](kit/data/catalogs/japan_field_bindings.zon) contains only offsets, record numbers, operations and hashes. The Japanese disc supplies the actual text, font masks and timing. The `--bind-japanese-dialogue` reference compiler accepts the NA 1.1 image, base field packet, output pack and an optional output index to regenerate the bindings when the base field program changes. A fresh campaign installation from only a Japanese disc still requires Japanese item-use rules, room art and UI, river crossings, the field program and remaining battle and presentation assets. Its world loader resolves the 12 region directories and their 138 field-file references. The party compiler already reads the roster, equipped inventory, rune ownership and weapon powers from Japan 1.1.

The pack supplies Japanese text for 226 of the 242 choice prompts. The 92 entries that still use English include the other 16 prompts across the campaign. The [Japanese package playback test](game/tests/canonical_localization.zig) opens the extracted package, advances every such entry through its final page and draws each page using the field renderer.

From this checkout, `make build DISC="Japan 1.1.bin" ZIG_BUILD_ARGS='compile-gameplay -- --service-catalog ../kit/work/scratch/jp-services'` writes the Japanese service catalogue. Its 71 shop records have the same stock IDs as NA 1.1, with Japanese names and greetings. All 23 blacksmith records have the same level limits. The two editions agree on the class and use fields for all 179 item IDs and on the bonus bytes for all 58 equipment records. Item 111, Old Book Vol. 6, has a stored price of 0 in Japan and 97 in NA. A fresh installation still needs the item rules for equipment, runes and field and battle effects. The field compiler also needs to follow the Japanese room and actor scripts from their own directories and match each dialogue instruction to its native text. This would let a Japanese campaign load its own event packet. The completion check is a clean package build with only `SLPM_860.17` available and a New Game replay through both endings.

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
| `french-chaos-romhack-1.2.zon` | The PAL boot and MAIN after applying Chaos Romhack's French 1.2 executable patches, with five additional glyphs. Pass the published ZIP or `Suikoden_v1.2.paq` with `PATCH` and the original European BIN, or select a pre-patched BIN with `ALLOW_PATCHED_DISC=1`. Item export applies the two executable patches. Field export also applies 59 area patches and checks each logical file against its independently reconstructed digest. |

The Japanese PlayStation the Best disc supplies its own item decoder and font when selected without a charmap. Further fan-patch presets require the corresponding disc encoding and font evidence. This export covers inventory names. The item's other behavior comes from the base campaign.

To play a PAL fan translation with one disc, build a clean European campaign and then use the same disc with the translation patch. This example creates a Spanish package. Set `PATCH` and `CHARMAP` to the corresponding German or French files for those translations.

Building the campaign directly from the German 1.00 or Spanish 0.8 patched BIN currently stops in the service compiler with `NameNotText`. The playable workflow below reads the gameplay rules from the clean disc and applies the patch's character map when exporting the language pack.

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
