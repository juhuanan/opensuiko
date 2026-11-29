PYTHON ?= .venv/bin/python
ZIG ?= $(if $(wildcard kit/work/cache/toolchains/zig-*-0.17.0/zig),$(abspath $(firstword $(wildcard kit/work/cache/toolchains/zig-*-0.17.0/zig))),zig)
# Optional machine-local paths for cache and temporary build storage.
-include kit/work/storage.mk
ifneq ($(strip $(SUIKODEN_BUILD_TMPDIR)),)
ifeq ($(shell test -d "$(SUIKODEN_BUILD_TMPDIR)" && test -w "$(SUIKODEN_BUILD_TMPDIR)" && echo yes),)
$(error Build temporary directory is unavailable: $(SUIKODEN_BUILD_TMPDIR). Mount the build drive or update kit/work/storage.mk)
endif
export TMPDIR := $(SUIKODEN_BUILD_TMPDIR)
endif

# Zig build caches. These grow to many GB across builds, so they live on the
# external SSD when it is mounted. Without external storage configured, use
# in-repo paths. Both are overridable.
ZIG_SSD_ROOT := $(if $(wildcard /Volumes/SSD),/Volumes/SSD/suikoden-cache,)
ifeq ($(ZIG_SSD_ROOT),)
export ZIG_GLOBAL_CACHE_DIR ?= $(CURDIR)/kit/work/cache/zig
ZIG_LOCAL_CACHE_DIR ?= $(CURDIR)/game/.zig-cache
else
export ZIG_GLOBAL_CACHE_DIR ?= $(ZIG_SSD_ROOT)/global
ZIG_LOCAL_CACHE_DIR ?= $(ZIG_SSD_ROOT)/cache
endif
ZIG_BUILD = cd game && $(ZIG) build --cache-dir "$(ZIG_LOCAL_CACHE_DIR)"

# Disc image for native compiler targets. Empty means the compiler resolves
# it exactly like disc.py: $SUIKODEN_DISC / $SUIKODEN_ISO, then
# cwd-relative disc/ candidates.
DISC ?= $(SUIKODEN_DISC)

.PHONY: help fmt-check prepare build test test-game test-kit test-duels duel-assets test-room room-assets restore-room inn-data shop-data battle-assets test-battles demo-assets test-demos journey-assets test-journey run-journey canonical-assets run-canonical opening-audio check bundle-macos assets
help:
	@echo "make test-duels Export and check every source-backed duel without windows"
	@echo "make fmt-check Check Zig source formatting without changing files"
	@echo "make test-world  Source and headless world/field/battle/session checks; no windows"
	@echo "make test-world-pixels  Export candidates, build and verify CPU pixels; no windows"
	@echo "make test-world-replay  Check supplied-checkpoint native replay without windows"
	@echo "make test-simulation-replay  Check public Journey input traces without disc assets"
	@echo "make test-journey  Check the connected forest episode without opening windows"
	@echo "make run-journey   Export and launch the canonical palace package"
	@echo "make check         Export canonical package and run campaign/doc gates without windows"
	@echo "make canonical-assets  Export canonical package artifacts under kit/work/build/canonical"
	@echo "make opening-audio     Export opening audio tracks under kit/work/build/opening/audio"
	@echo "make bundle-macos      Build and bundle the macOS application"
	@echo "make world-art         Export world map tile and layer metadata"
	@echo "make world-data        Export world map travel rules and encounters"
	@echo "make world-battle-art  Export world map battle backdrop art"
	@echo "make test-game         Run Zig game tests only"
	@echo "make test-kit          Run Python kit unit tests only"
	@echo "make prepare   Restore ignored compatibility paths after checkout"
	@echo "make build     Compile the Zig + raylib game (suikoden-journey)"
	@echo "make test-demos Check demo exports and all headless walkthroughs"
	@echo "make test-battles Check trial source data and headless combat"
	@echo "make room-assets  Export first-room candidates (no promotion)"
	@echo "make restore-room Restore the exact package already reviewed by the user"
	@echo "make test-room Check native collision/export gates and play through the candidate"
	@echo "make shop-data Regenerate tracked consumable/shop rules"
	@echo "make inn-data-zig  Compile candidate inn ZON from the private disc"
	@echo "make test-inn-compiler  Compare native inn output with the tracked inn.zon"
	@echo "make test-disc-compiler  Gate the native disc reader and LZSS decoder against the Python oracle"
	@echo "make test-duels-compiler  Compare native duel rules ZON with tracked game/assets/duels.zon"
	@echo "make test-duel-presentation-compiler  Verify native duel presentation determinism"
	@echo "make test-war-rules-compiler  Compare native war scenarios ZON with tracked game/assets/war/scenarios.zon"
	@echo "make test-war-visual-compiler  Verify native war visual decodes are deterministic"
	@echo "make test-war-text-compiler  Verify native war text rows are deterministic"
	@echo "make test-war-package-compiler  Compare the native war package with tracked ZON artifacts"
	@echo "make test-items-compiler  Compare native shop rules JSON (float particle tables) with the Python reference"
	@echo "make test-ledger-compiler  Compare the native item identity packet with the tracked reference"
	@echo "make test-audio-compiler  Compare native SPU ADPCM WAVs with the Python reference decode"
	@echo "make test-defeat-audio-compiler  Compare the native Form 2 CD-XA decode with the Python reference"
	@echo "make test-region-bgm-compiler  Compare the native region BGM manifest and all 23 WAVs with Python"
	@echo "make test-vab-compiler  Compare native VAB/VAG sample WAVs with the independent Python oracle"
	@echo "make test-dice-audio-compiler  Compare native dice and field/founding audio with export_dice_audio.py"
	@echo "make test-all-audio-compilers  Run audio unit tests plus every native audio compiler"
	@echo "make test-field-compiler  Compare the native P3 field-event packet with the Python reference"
	@echo "make test-room-art-compiler  Verify native room PNGs, atlas, room.zon and ui.zon are deterministic"
	@echo "make test-encounter-compiler  Verify native world encounter ZON determinism"
	@echo "make test-battle-compiler  Compare native battle section decodes with the Python references"
	@echo "make test-gameplay-compiler  Compare native C1-C8 outputs with tracked ZON/JSON artifacts and Python oracles"
	@echo "make test      Run game behavior and kit compatibility gates"
	@echo "make assets    Full private-disc candidate rebuild (no promotion)"

fmt-check:
	$(ZIG) fmt --check game/build.zig game/build.zig.zon game/src game/tests game/assets

prepare:
	$(PYTHON) kit/tools/prepare_layout.py

build:
	$(ZIG_BUILD) $(ZIG_BUILD_ARGS)

duel-assets: prepare
	$(PYTHON) kit/tools/export_duels.py

test-duels: duel-assets
	$(PYTHON) kit/tests/test_ikki_rules.py
	$(PYTHON) kit/tests/test_ikki_animations.py
	$(PYTHON) kit/tests/test_ikki_clut_trace.py
	$(PYTHON) kit/tests/test_duel_embedded_residency.py
	$(PYTHON) kit/tests/test_duel_presentation.py
	$(PYTHON) kit/tests/test_mode_map.py
	cd game && $(ZIG) build --cache-dir "$(ZIG_LOCAL_CACHE_DIR)" test --summary all

battle-assets: prepare
	$(PYTHON) kit/tools/regress.py
	$(PYTHON) kit/tools/export_battle_trial.py

test-battles: battle-assets
	$(PYTHON) kit/tests/test_battle_trial_export.py
	cd game && $(ZIG) build --cache-dir "$(ZIG_LOCAL_CACHE_DIR)" test

journey-assets: prepare
	$(PYTHON) kit/tools/regress.py
	$(PYTHON) kit/tools/export_journey.py
	$(PYTHON) kit/tools/export_world_battle.py --region c-actors

run-journey: canonical-assets
	cd game && ./zig-out/bin/suikoden-journey "$(CURDIR)/kit/work/build/canonical"

opening-audio:
	$(PYTHON) kit/tools/export_opening_audio.py

canonical-assets:
	cd game && $(ZIG) build build-journey --cache-dir "$(ZIG_LOCAL_CACHE_DIR)"
	rm -rf kit/work/build/canonical
	mkdir -p kit/work/build/canonical/battle kit/work/build/canonical/party
	cp game/assets/party_session/catalogue.json kit/work/build/canonical/party/
	cp game/assets/magic_actions/ownership_bindings.json kit/work/build/canonical/party/
	mkdir -p kit/work/build/canonical/audio
	rm -rf kit/work/build/audio-native
	$(ZIG_BUILD) compile-audio -- --audio ../kit/work/build/audio-native/all ../kit/data/catalogs/extracted/iso_files.json
	cp kit/work/build/audio-native/all/opening/audio.zon kit/work/build/canonical/audio/audio.json
	cp kit/work/build/audio-native/all/opening/*.wav kit/work/build/canonical/audio/
	cp kit/work/build/audio-native/all/battle/battle.zon kit/work/build/canonical/audio/battle.json
	cp kit/work/build/audio-native/all/battle/battle.wav kit/work/build/canonical/audio/
	cp kit/work/build/audio-native/all/battle/boss.wav kit/work/build/canonical/audio/
	cp kit/work/build/audio-native/all/battle/victory.wav kit/work/build/canonical/audio/
	cp kit/work/build/audio-native/all/battle/battle_provenance.zon kit/work/build/canonical/audio/battle_provenance.json
	$(ZIG_BUILD) compile-defeat -- --defeat ../kit/work/build/audio-native/defeat ../kit/data/catalogs/extracted/iso_files.json
	cp kit/work/build/audio-native/defeat/defeat.wav kit/work/build/canonical/audio/defeat.wav
	cp kit/work/build/audio-native/defeat/defeat.zon kit/work/build/canonical/audio/defeat.json
	cp kit/work/build/audio-native/defeat/defeat_provenance.zon kit/work/build/canonical/audio/defeat_provenance.json
	$(ZIG_BUILD) compile-region -- --region ../kit/work/build/audio-native/region ../kit/data/catalogs/extracted/iso_files.json
	cp kit/work/build/audio-native/region/region_bgm.zon kit/work/build/canonical/audio/region_bgm.json
	rm -rf kit/work/build/canonical/audio/bgm
	cp -R kit/work/build/audio-native/region/bgm kit/work/build/canonical/audio/bgm
	$(ZIG_BUILD) assemble-package -- ../kit/work/build/opening/scene.json ../kit/work/build/canonical
	$(PYTHON) kit/tools/compose_canonical_art.py --skip-title-movies
	$(ZIG_BUILD) compile-ui-media -- title ../kit/work/build/canonical/.title-native
	mv kit/work/build/canonical/.title-native/title kit/work/build/canonical/title
	mv kit/work/build/canonical/.title-native/title-source.zon kit/work/build/canonical/title/
	rmdir kit/work/build/canonical/.title-native
	$(ZIG_BUILD) compile-ui-media -- movies ../kit/work/build/canonical/.movies-native
	mv kit/work/build/canonical/.movies-native/video kit/work/build/canonical/video
	mv kit/work/build/canonical/.movies-native/movies-source.zon kit/work/build/canonical/video/
	rmdir kit/work/build/canonical/.movies-native
	$(ZIG_BUILD) compile-duel-presentation -- ../kit/work/build/canonical/duel
	cp kit/work/build/canonical/duel/duel/* kit/work/build/canonical/duel/
	rm -rf kit/work/build/canonical/duel/duel
	cp kit/work/build/journey/battle/* kit/work/build/canonical/battle/
	$(PYTHON) kit/tools/export_opening_profiles.py
	$(PYTHON) kit/tools/export_opening_field_package.py
	$(PYTHON) kit/tools/room_battle_package.py kit/work/build/canonical \
		game/assets/campaign/opening/field_events.json $(wildcard game/assets/campaign/opening/field_rooms/field_events.json)
	$(ZIG_BUILD) compile-inn -- --field-zon ../kit/work/build/canonical/battle/field_events.json ../kit/work/build/canonical/battle/field_events.zon
	rm kit/work/build/canonical/battle/field_events.json
	if [ -d game/assets/campaign/opening/field_rooms ] || [ -f game/assets/campaign/opening/field_events.json ]; then game/zig-out/bin/suikoden-journey --check-content "$(CURDIR)/kit/work/build/canonical"; fi

run-canonical: run-journey

# Fresh headless package qualification; no Python tools or prebuilt journey
# assets participate. Keep separate from the existing package until parity.
CANONICAL_NATIVE_OUT ?= kit/work/scratch/canonical-native
NATIVE_OUT := $(abspath $(CANONICAL_NATIVE_OUT))
NATIVE_BUILD = $(ZIG_BUILD) -Doptimize=ReleaseSafe
.PHONY: canonical-native-candidate
canonical-native-candidate:
	@case "$$(cd "$$(dirname "$(NATIVE_OUT)")" && pwd -P)/" in \
		"$$(cd kit/work/scratch && pwd -P)/"*|"$$(cd kit/work/build && pwd -P)/"*) ;; \
		*) echo "Native output must be a new directory under kit/work/scratch or kit/work/build" >&2; exit 1;; \
	esac
	mkdir "$(NATIVE_OUT)"
	mkdir "$(NATIVE_OUT)/party"
	cp game/assets/party_session/catalogue.json game/assets/magic_actions/ownership_bindings.json "$(NATIVE_OUT)/party/"
	$(NATIVE_BUILD) compile-room-art -- --room-art "$(NATIVE_OUT)"
	$(NATIVE_BUILD) compile-battle-full -- --battle-full "$(NATIVE_OUT)/battle"
	$(NATIVE_BUILD) compile-journey-encounters -- --journey-encounters "$(NATIVE_OUT)/room.zon" assets/campaign/journey_base.zon "$(NATIVE_OUT)/battle/trial.zon" "$(NATIVE_OUT)/battle/provenance.zon" "$(NATIVE_OUT)/journey.zon"
	$(NATIVE_BUILD) compile-canonical-audio -- --canonical-audio "$(NATIVE_OUT)/audio"
	mv "$(NATIVE_OUT)/audio/audio.zon" "$(NATIVE_OUT)/audio/audio.json"
	mv "$(NATIVE_OUT)/audio/battle.zon" "$(NATIVE_OUT)/audio/battle.json"
	mv "$(NATIVE_OUT)/audio/defeat.zon" "$(NATIVE_OUT)/audio/defeat.json"
	mv "$(NATIVE_OUT)/audio/region_bgm.zon" "$(NATIVE_OUT)/audio/region_bgm.json"
	$(NATIVE_BUILD) compile-dice-audio -- --dice-audio "$(NATIVE_OUT)/.dice-audio"
	$(NATIVE_BUILD) compile-battle-sfx -- --battle-sfx "$(NATIVE_OUT)/.battle-sfx" --cues 0501,050c,0518,051a,051b,0570,0571,0572,1000
	$(NATIVE_BUILD) merge-sfx -- --merge-sfx "$(NATIVE_OUT)/.dice-audio/sfx/battle_sfx.zon" "$(NATIVE_OUT)/.battle-sfx/battle_sfx.zon" "$(NATIVE_OUT)/audio/sfx/battle_sfx.json"
	mv "$(NATIVE_OUT)/.dice-audio/dice.zon" "$(NATIVE_OUT)/audio/dice.json"
	mv "$(NATIVE_OUT)/.dice-audio/"*.wav "$(NATIVE_OUT)/audio/"
	cp "$(NATIVE_OUT)/.dice-audio/sfx/"*.wav "$(NATIVE_OUT)/.battle-sfx/"*.wav "$(NATIVE_OUT)/audio/sfx/"
	mv "$(NATIVE_OUT)/.dice-audio/dice_provenance.zon" "$(NATIVE_OUT)/audio/"
	mv "$(NATIVE_OUT)/.dice-audio/sfx/battle_sfx.zon" "$(NATIVE_OUT)/audio/sfx/dice-source.zon"
	mv "$(NATIVE_OUT)/.battle-sfx/battle_sfx.zon" "$(NATIVE_OUT)/audio/sfx/battle-source.zon"
	rm "$(NATIVE_OUT)/.dice-audio/sfx/"*.wav "$(NATIVE_OUT)/.battle-sfx/"*.wav "$(NATIVE_OUT)/audio/sfx/battle_sfx.zon"
	rmdir "$(NATIVE_OUT)/.dice-audio/sfx" "$(NATIVE_OUT)/.dice-audio" "$(NATIVE_OUT)/.battle-sfx"
	$(NATIVE_BUILD) compile-dice-art -- --dice-art "$(NATIVE_OUT)/dice"
	$(NATIVE_BUILD) compile-field -- --field "$(NATIVE_OUT)/battle/field_events.zon" "$(NATIVE_OUT)/canonical_field_art.zon" assets/campaign/field_policy.zon
	$(NATIVE_BUILD) compile-duel-presentation -- "$(NATIVE_OUT)/.duel-native"
	mv "$(NATIVE_OUT)/.duel-native/duel" "$(NATIVE_OUT)/duel"
	mv "$(NATIVE_OUT)/.duel-native/duels.zon" "$(NATIVE_OUT)/duel/"
	rmdir "$(NATIVE_OUT)/.duel-native"
	$(NATIVE_BUILD) compile-ui-media -- title "$(NATIVE_OUT)/.title-native"
	mv "$(NATIVE_OUT)/.title-native/title" "$(NATIVE_OUT)/title"
	mv "$(NATIVE_OUT)/.title-native/title-source.zon" "$(NATIVE_OUT)/title/"
	rmdir "$(NATIVE_OUT)/.title-native"
	$(NATIVE_BUILD) compile-ui-media -- movies "$(NATIVE_OUT)/.movies-native"
	mv "$(NATIVE_OUT)/.movies-native/video" "$(NATIVE_OUT)/video"
	mv "$(NATIVE_OUT)/.movies-native/movies-source.zon" "$(NATIVE_OUT)/video/"
	rmdir "$(NATIVE_OUT)/.movies-native"
	$(ZIG_BUILD) build-journey
	game/zig-out/bin/suikoden-journey --check-content "$(NATIVE_OUT)"

test-journey: journey-assets
	$(PYTHON) kit/tests/test_preparation.py
	$(PYTHON) kit/tests/test_rune_preparation.py
	$(PYTHON) kit/tests/test_magic_expansion.py
	$(PYTHON) kit/tests/test_poison_rules.py
	$(PYTHON) kit/tests/test_front_promotion.py
	$(PYTHON) kit/tests/test_passive_runes_port.py
	$(PYTHON) kit/tests/test_balloon_departure.py
	$(PYTHON) kit/tests/test_enemy_policies.py
	$(PYTHON) kit/tests/test_spell_effect_sources.py
	$(PYTHON) kit/tests/test_spell_effect_entries.py
	$(PYTHON) kit/tests/test_battle_effect_vertices.py
	$(PYTHON) kit/tests/test_battle_drops.py
	$(PYTHON) kit/tests/test_spell_scene_source.py
	$(PYTHON) kit/tests/test_spell_scene_objects.py
	$(PYTHON) kit/tests/test_spell_scene_columns.py
	$(PYTHON) kit/tests/test_spell_scene_wind.py
	$(PYTHON) kit/tests/test_spell_scene_export.py
	$(PYTHON) kit/tests/test_battle_audio.py
	$(PYTHON) kit/tests/test_guardian_rule.py
	$(PYTHON) kit/tests/test_spell_effect_sweep.py
	$(PYTHON) kit/tests/test_counter_capabilities.py
	$(PYTHON) kit/tests/test_parry_capabilities.py
	$(PYTHON) kit/tests/test_counter_actor_export.py
	$(PYTHON) kit/tests/test_strong_arm_export.py
	$(PYTHON) kit/tests/test_c_archer_program.py
	$(PYTHON) kit/tests/test_world_c_actor_export.py
	$(PYTHON) kit/tests/test_battle_sleep_lifecycle.py
	$(PYTHON) kit/tests/test_battle_status_art.py
	$(PYTHON) kit/tests/test_battle_item_actor_art.py
	$(PYTHON) kit/tests/test_enemy_magic_export.py
	$(PYTHON) kit/tests/test_physical_runes_port.py
	$(PYTHON) kit/tests/test_storage_port.py
	$(PYTHON) kit/tests/test_appraisal_port.py
	$(PYTHON) kit/tests/test_journey_battle.py
	$(PYTHON) kit/tests/test_journey_export.py
	$(PYTHON) kit/tests/test_enemy_rewards.py
	$(PYTHON) kit/tests/test_talisman_unite.py
	$(PYTHON) kit/tests/test_first_room_export.py
	cd game && $(ZIG) build --cache-dir "$(ZIG_LOCAL_CACHE_DIR)" test

demo-assets: prepare
	$(PYTHON) kit/tools/regress.py
	$(PYTHON) kit/tools/export_demo_batch.py

test-demos: demo-assets
	$(PYTHON) kit/tests/test_demo_batch_export.py
	$(PYTHON) kit/tests/test_character_record_fields.py
	$(PYTHON) kit/tests/test_battle_range.py
	$(PYTHON) kit/tests/test_battle_exit.py
	$(PYTHON) kit/tests/test_talisman_unite.py
	$(PYTHON) kit/tests/test_battle_trial_export.py
	cd game && $(ZIG) build --cache-dir "$(ZIG_LOCAL_CACHE_DIR)" test

room-assets: prepare
	$(PYTHON) kit/tools/regress.py
	$(PYTHON) kit/tools/export_first_room.py

restore-room:
	$(PYTHON) kit/tools/export_first_room.py --restore-reviewed

.PHONY: inn-data-zig test-inn-compiler disc-parity-oracle test-disc-compiler
# VB6.BIN LBA/size/sha256 are pinned in game/assets/inn.provenance.json and
# in game/src/compiler/main.zig. The compiler reads the disc directly and
# refuses an image whose VB6 bytes do not match the pinned hash.
inn-data-zig:
	@mkdir -p kit/work/build/inn-zig
	@set -eu; \
		tmp=$$(mktemp -d kit/work/build/inn-zig/.compile.XXXXXX); \
		trap 'rm -rf "$$tmp"' EXIT; \
		( $(ZIG_BUILD) compile-inn -- --disc $(DISC) ) > "$$tmp/inn.zon"; \
		mv "$$tmp/inn.zon" kit/work/build/inn-zig/inn.zon

test-inn-compiler: inn-data-zig
	$(MAKE) build ZIG_BUILD_ARGS=test-zon-data
	cmp game/assets/inn.zon kit/work/build/inn-zig/inn.zon

disc-parity-oracle: prepare
	$(PYTHON) kit/tools/export_disc_parity.py

# P0 foundation gates: the native disc reader must reproduce the Python
# oracle byte-for-byte across the whole disc file catalog, and the native
# LZSS decoder must replay the golden fixtures regress.py uses. When both
# containers are present the sweep also runs against the raw .bin, so the
# MODE2/2352 extraction path is gated, not just the auto-resolved .iso
# (disc.py guarantees both give identical logical bytes per LBA).
test-disc-compiler: disc-parity-oracle
	$(MAKE) build ZIG_BUILD_ARGS=test-compiler
	( $(ZIG_BUILD) compile-inn -- --verify-disc ../kit/work/build/disc-parity/oracle.json )
	@if [ -f "disc/Suikoden (v1.1).bin" ]; then SUIKODEN_DISC="../disc/Suikoden (v1.1).bin"; export SUIKODEN_DISC; ( $(ZIG_BUILD) compile-inn -- --verify-disc ../kit/work/build/disc-parity/oracle.json ); fi
	( $(ZIG_BUILD) compile-inn -- --verify-lzss ../kit/tests/fixtures/lzss )

.PHONY: duels-data-zig test-duels-compiler
# The three duel overlays' LBA/size/sha256 and the fighter family contexts
# (from kit/tools/ikki_clut_trace.py) are pinned in game/src/compiler/duels.zig.
duels-data-zig:
	@mkdir -p kit/work/build/duels-zig
	@set -eu; \
		tmp=$$(mktemp -d kit/work/build/duels-zig/.compile.XXXXXX); \
		trap 'rm -rf "$$tmp"' EXIT; \
		( $(ZIG_BUILD) compile-duels -- --duels $(DISC) ) > "$$tmp/duels.zon"; \
		mv "$$tmp/duels.zon" kit/work/build/duels-zig/duels.zon

# P1 semantic-exporter gate: the native duel compiler must reproduce the
# Python reference byte-for-byte. The reference is regenerated from the
# same disc first, so the comparison is native-vs-Python on identical
# source bytes.
test-duels-compiler: duels-data-zig
	cmp game/assets/duels.zon kit/work/build/duels-zig/duels.zon

.PHONY: test-duel-presentation-compiler
test-duel-presentation-compiler: prepare
	@mkdir -p kit/work/build
	@set -eu; \
		tmp=$$(mktemp -d kit/work/build/duel-parity.XXXXXX); \
		trap 'rm -rf "$$tmp"' EXIT; \
		( $(ZIG_BUILD) compile-duel-presentation -- "../$$tmp/native" ); \
		( $(ZIG_BUILD) compile-duel-presentation -- "../$$tmp/repeat" ); \
		diff -r "$$tmp/native" "$$tmp/repeat"; \
		echo "PASS: native duel presentation is deterministic"

.PHONY: test-war-rules-compiler
test-war-rules-compiler: prepare
	@mkdir -p kit/work/build
	@set -eu; \
		tmp=$$(mktemp -d kit/work/build/war-rules-parity.XXXXXX); \
		trap 'rm -rf "$$tmp"' EXIT; \
		( $(ZIG_BUILD) compile-war-rules -- "../$$tmp/native" ); \
		cmp game/assets/war/scenarios.zon "$$tmp/native/war/scenarios.zon"

.PHONY: test-war-visual-compiler
test-war-visual-compiler: prepare
	@mkdir -p kit/work/build
	@set -eu; \
		tmp=$$(mktemp -d kit/work/build/war-visual-parity.XXXXXX); \
		trap 'rm -rf "$$tmp"' EXIT; \
		( $(ZIG_BUILD) verify-war-visual -- "../$$tmp/native" ); \
		( $(ZIG_BUILD) verify-war-visual -- "../$$tmp/repeat" ); \
		diff -r "$$tmp/native" "$$tmp/repeat"; \
		echo "PASS: native war visual verification is deterministic"

.PHONY: test-war-text-compiler
test-war-text-compiler: prepare
	@mkdir -p kit/work/build
	@set -eu; \
		tmp=$$(mktemp -d kit/work/build/war-text-parity.XXXXXX); \
		trap 'rm -rf "$$tmp"' EXIT; \
		( $(ZIG_BUILD) verify-war-text -- "../$$tmp/native" ); \
		( $(ZIG_BUILD) verify-war-text -- "../$$tmp/repeat" ); \
		diff -r "$$tmp/native" "$$tmp/repeat"; \
		echo "PASS: native war text verification is deterministic"

.PHONY: test-war-package-compiler
test-war-package-compiler: prepare
	@mkdir -p kit/work/build
	@set -eu; \
		tmp=$$(mktemp -d kit/work/build/war-package-parity.XXXXXX); \
		trap 'rm -rf "$$tmp"' EXIT; \
		( $(ZIG_BUILD) compile-war-package -- "../$$tmp/native" ); \
		( $(ZIG_BUILD) compile-war-package -- "../$$tmp/repeat" ); \
		diff -r "$$tmp/native" "$$tmp/repeat"; \
		for asset in content_manifest.zon resources.bin resources.zig scenarios.zon; do \
			cmp "game/assets/war/$$asset" "$$tmp/native/war/$$asset"; \
		done; \
		echo "PASS: native war package matches tracked ZON artifacts and is deterministic"

.PHONY: items-data-zig test-items-compiler
# Shop rules: sources pinned in game/src/compiler/items.zig (VB6.BIN, the
# headerless MAIN.EXE image at 0x800C0800, BATTLE.BIN section 0's f-record).
items-data-zig:
	@mkdir -p kit/work/build/items-zig
	@set -eu; \
		( $(ZIG_BUILD) compile-items -- --items ../kit/work/build/items-zig ) >/dev/null

# P1 float-parity stress case: the shop rules' particle tables are exact
# dyadic rationals printed through the JSON writer's dyadic formatter. The
# Python reference (items.json + items.provenance.json) is regenerated
# first; both files must be cmp-identical.
test-items-compiler: shop-data items-data-zig
	cmp game/assets/items.json kit/work/build/items-zig/items.json
	cmp game/assets/items.provenance.json kit/work/build/items-zig/items.provenance.json

.PHONY: ledger-data-zig test-ledger-compiler
# The item identity packet: the admission fingerprint
# (identity_metadata_sha256) is validated in the compiler through the
# canonical export_common form; the packet is sealed with the version-1
# semantic wire digest.
ledger-data-zig:
	@mkdir -p kit/work/build/ledger-zig
	@set -eu; \
		( $(ZIG_BUILD) compile-ledger -- --ledger ../kit/work/build/ledger-zig ../kit/data/curated/item_runtime_admission.json ) >/dev/null

# P1 identity gate: the native ledger compiler must reproduce the tracked
# identity-hashed packet byte-for-byte. The tracked packet is kept current
# by make check's generate_item_ledger.py --verify run; the cmp proves
# native parity with it.
test-ledger-compiler: ledger-data-zig
	cmp game/assets/campaign_policies/item_shared_ledger.zon kit/work/build/ledger-zig/item_shared_ledger.zon

.PHONY: gameplay-data-zig test-gameplay-compiler
gameplay-data-zig:
	@mkdir -p kit/work/build/gameplay-zig
	@set -eu; \
		( $(ZIG_BUILD) compile-gameplay -- --all ../kit/work/build/gameplay-zig ) >/dev/null

test-gameplay-compiler: gameplay-data-zig
	@mkdir -p kit/work/build/gameplay-py
	$(PYTHON) kit/tools/character_table.py --json kit/work/build/gameplay-py/character_templates.json
	$(PYTHON) kit/tools/item_tables.py --verify --json kit/work/build/gameplay-py/item_tables.json
	$(PYTHON) kit/tools/growth_rules.py --json > kit/work/build/gameplay-py/growth_rules.json
	$(PYTHON) kit/tools/exp_award.py --json > kit/work/build/gameplay-py/exp_award.json
	$(PYTHON) kit/tools/export_party_session_catalogue.py kit/work/build/gameplay-py/catalogue.json
	$(PYTHON) kit/tools/export_party_session_crystals.py game/assets/magic_actions/catalogue.json kit/work/build/gameplay-py/crystals.json
	$(PYTHON) kit/tools/spell_rules.py --check
	cmp kit/work/build/gameplay-py/catalogue.json kit/work/build/gameplay-zig/catalogue.json
	cmp kit/work/build/gameplay-py/crystals.json kit/work/build/gameplay-zig/crystals.json
	cmp game/assets/battle_systems/spell_rules.json kit/work/build/gameplay-zig/spell_rules.json
	cmp game/assets/profiles/character_weapons.json kit/work/build/gameplay-zig/character_weapons.json
	cmp game/assets/campaign_policies/item_shared_ledger.zon kit/work/build/gameplay-zig/item_shared_ledger.zon
	cmp game/assets/items.zon kit/work/build/gameplay-zig/items.zon
	cmp game/assets/items.provenance.zon kit/work/build/gameplay-zig/items.provenance.zon
	cmp game/assets/inn.provenance.json kit/work/build/gameplay-zig/inn.provenance.json
	cmp game/assets/inn.zon kit/work/build/gameplay-zig/inn.zon
	$(PYTHON) -c 'import json, pathlib; \
	py=lambda n: json.loads(pathlib.Path("kit/work/build/gameplay-py",n).read_text()); \
	zg=lambda n: json.loads(pathlib.Path("kit/work/build/gameplay-zig",n).read_text()); \
	assert py("character_templates.json") == zg("character_templates.json"), "character_templates mismatch"; \
	it_py, it_zg = py("item_tables.json"), zg("item_tables.json"); \
	assert {k: it_py[k] for k in it_zg} == it_zg, "item_tables mismatch"; \
	gr_py, gr_zg = py("growth_rules.json"), zg("growth_rules.json"); \
	gr_keys = ("exp_per_level","max_level","stat_table_va","hp_table_va","stat_table","hp_table","stat_tier_bands","hp_tier_bands"); \
	assert {k: gr_py[k] for k in gr_keys} == {k: gr_zg[k] for k in gr_keys}, "growth_rules mismatch"; \
	ea_py, ea_zg = py("exp_award.json"), zg("exp_award.json"); \
	ea_norm = {"xp_table_base": ea_py["terms"]["xp_table"]["base"], "dl_range": ea_py["terms"]["xp_table"]["dl_range"], "entries": ea_py["terms"]["xp_table"]["entries"], "min_award": ea_py["terms"]["min_award"]["value"], "double_class": ea_py["terms"]["doubling"]["class"]}; \
	assert ea_norm == ea_zg, "exp_award mismatch"; \
	print("ALL C1-C8 JSON & BINARY PARITY CHECKS PASSED")'

.PHONY: audio-data-zig test-audio-compiler
# The opening/battle audio candidates: MAIN.EXE's .8 stream directory at
# 0x80164E68 joined against the tracked ISO catalog; the SPU ADPCM decode
# reproduces the hardware's int16 masking (dot8-spu-v1/low-first).
audio-data-zig:
	@mkdir -p kit/work/build/audio-zig
	@set -eu; \
		( $(ZIG_BUILD) compile-audio -- --audio ../kit/work/build/audio-zig ../kit/data/catalogs/extracted/iso_files.json ) >/dev/null

# P2 audio gate: the native decode must reproduce the Python reference
# WAVs byte-for-byte -- pure decoded PCM, no formatting ambiguity. The
# references are regenerated from the same disc first.
test-audio-compiler: audio-data-zig
	$(PYTHON) kit/tools/export_opening_audio.py
	$(PYTHON) kit/tools/export_battle_audio.py --out kit/work/build/audio-py/battle
	cmp kit/work/build/opening/audio/audio.json kit/work/build/audio-zig/opening/audio.json
	cmp kit/work/build/opening/audio/palace.wav kit/work/build/audio-zig/opening/palace.wav
	cmp kit/work/build/opening/audio/audience.wav kit/work/build/audio-zig/opening/audience.wav
	cmp kit/work/build/opening/audio/provenance.json kit/work/build/audio-zig/opening/provenance.json
	cmp kit/work/build/audio-py/battle/battle.json kit/work/build/audio-zig/battle/battle.json
	cmp kit/work/build/audio-py/battle/battle.wav kit/work/build/audio-zig/battle/battle.wav
	cmp kit/work/build/audio-py/battle/boss.wav kit/work/build/audio-zig/battle/boss.wav
	cmp kit/work/build/audio-py/battle/victory.wav kit/work/build/audio-zig/battle/victory.wav
	cmp kit/work/build/audio-py/battle/battle_provenance.json kit/work/build/audio-zig/battle/battle_provenance.json

.PHONY: defeat-audio-zig test-defeat-audio-compiler
# The game-over CD-XA candidate: GAMEOVER.BIN's pinned initializer and
# the MAIN descriptor at 0x80164E48 bind file/channel 1/2 of XA1.; the
# stream itself is Form 2, so this is the pipeline's resolveRaw consumer
# (game/src/compiler/defeat.zig, xa-stereo-4bit-v2).
defeat-audio-zig:
	@mkdir -p kit/work/build/defeat-zig
	@set -eu; \
		( $(ZIG_BUILD) compile-defeat -- --defeat ../kit/work/build/defeat-zig ../kit/data/catalogs/extracted/iso_files.json ) >/dev/null

# P2 Form 2 gate: the XA decode must reproduce the Python reference WAV
# byte-for-byte, and the provenance's raw-sector hash binds the exact
# selected Form 2 sectors.
test-defeat-audio-compiler: defeat-audio-zig
	$(PYTHON) kit/tools/export_defeat_audio.py --out kit/work/build/audio-py/defeat
	cmp kit/work/build/audio-py/defeat/defeat.wav kit/work/build/defeat-zig/defeat.wav
	cmp kit/work/build/audio-py/defeat/defeat.json kit/work/build/defeat-zig/defeat.json
	cmp kit/work/build/audio-py/defeat/defeat_provenance.json kit/work/build/defeat-zig/defeat_provenance.json

.PHONY: region-bgm-zig test-region-bgm-compiler
# The region BGM manifest: MAIN's selector table at 0x80171C2C, the
# narrow room-music input (or standalone area scan), the pinned area
# fallbacks, Kasios's playlist order from SD_TEST.BIN, and native
# deterministic synthesis of the three authored Kasios tracks (17/21/23).
region-bgm-zig:
	@mkdir -p kit/work/build/region-zig
	@set -eu; \
		( $(ZIG_BUILD) compile-region -- --region ../kit/work/build/region-zig ../kit/data/catalogs/extracted/iso_files.json ) >/dev/null

# P2 region gate: the manifest and ALL 23 WAVs (20 disc-derived + 3
# authored Kasios tracks) must match the regenerated Python reference
# byte-for-byte.
test-region-bgm-compiler: region-bgm-zig
	$(PYTHON) kit/tools/export_region_bgm.py kit/work/build/audio-py/region
	cmp kit/work/build/audio-py/region/region_bgm.json kit/work/build/region-zig/region_bgm.json
	@set -eu; for f in kit/work/build/audio-py/region/bgm/*.wav; do \
		cmp "$$f" "kit/work/build/region-zig/bgm/$$(basename "$$f")"; \
	done

.PHONY: sound-context-zig battle-sfx-zig dice-audio-zig field-audio-zig test-dice-audio-compiler canonical-audio-zig test-all-audio-compilers
sound-context-zig:
	@mkdir -p kit/work/build/sound-context-zig
	@set -eu; \
		( $(ZIG_BUILD) compile-sound-context -- --sound-context ../kit/work/build/sound-context-zig/battle_sound_context.json ) >/dev/null

battle-sfx-zig:
	@rm -rf kit/work/build/battle-sfx-zig
	@mkdir -p kit/work/build/battle-sfx-zig
	@set -eu; \
		( $(ZIG_BUILD) compile-battle-sfx -- --battle-sfx ../kit/work/build/battle-sfx-zig --cues 0501,0505,050c,051a,051b,052a,0572,0813,0819 ../kit/data/catalogs/extracted/iso_files.json ) >/dev/null

dice-audio-zig:
	@rm -rf kit/work/build/dice-audio-zig
	@mkdir -p kit/work/build/dice-audio-zig
	@set -eu; \
		( $(ZIG_BUILD) compile-dice-audio -- --dice-audio ../kit/work/build/dice-audio-zig ../kit/data/catalogs/extracted/iso_files.json ) >/dev/null

field-audio-zig:
	@rm -rf kit/work/build/field-audio-zig
	@mkdir -p kit/work/build/field-audio-zig
	@set -eu; \
		( $(ZIG_BUILD) compile-field-audio -- --field-audio ../kit/work/build/field-audio-zig ../kit/data/catalogs/extracted/iso_files.json ) >/dev/null

test-dice-audio-compiler: dice-audio-zig field-audio-zig
	$(PYTHON) kit/tests/test_dice_audio_compiler.py kit/work/build/dice-audio-zig kit/work/build/field-audio-zig

canonical-audio-zig:
	@rm -rf kit/work/build/canonical-audio-zig
	@mkdir -p kit/work/build/canonical-audio-zig
	@set -eu; \
		( $(ZIG_BUILD) compile-canonical-audio -- --canonical-audio ../kit/work/build/canonical-audio-zig ../kit/data/catalogs/extracted/iso_files.json ) >/dev/null

test-all-audio-compilers:
	$(MAKE) build ZIG_BUILD_ARGS=test
	$(MAKE) audio-data-zig defeat-audio-zig region-bgm-zig battle-sfx-zig dice-audio-zig field-audio-zig canonical-audio-zig vab-zig sound-context-zig
	$(MAKE) build ZIG_BUILD_ARGS=test-audio

.PHONY: vab-zig test-vab-compiler
# Version-6 VAB banks: the size table at 0x20 + 128*16 + ps*512 gives
# exact 8-byte-unit VAG extents; each extent decodes through the shared SPU
# ADPCM core to a mono 44.1 kHz WAV.
vab-zig:
	@mkdir -p kit/work/build/vab-zig
	@set -eu; \
		( $(ZIG_BUILD) compile-vab -- --vab ../kit/work/build/vab-zig ../kit/data/catalogs/extracted/iso_files.json ) >/dev/null

# P2 VAB/VAG foundation gate: the independent Python oracle regenerates
# all three banks from the disc and compares every WAV byte-for-byte.
test-vab-compiler: vab-zig
	$(PYTHON) kit/tests/test_vab_compiler.py kit/work/build/vab-zig

.PHONY: field-zig test-field-compiler
# P3 pilot: the qualified VA3 room 3 static conversation. Actor atlas
# rectangles come from the decoded art metadata (P4); the event packet,
# predicates, text lowering, IR, dialogue and identities are native.
field-zig:
	@mkdir -p kit/work/build/field-zig
	@set -eu; \
		( $(ZIG_BUILD) compile-field -- --field ../kit/work/build/field-zig/field_events.json ) >/dev/null

test-field-compiler: field-zig
	$(PYTHON) kit/tests/test_field_compiler.py kit/work/build/field-zig/field_events.json

.PHONY: room-art-zig test-room-art-compiler
room-art-zig:
	@rm -rf kit/work/build/room-art-zig
	@mkdir -p kit/work/build/room-art-zig
	@set -eu; \
		( $(ZIG_BUILD) -Doptimize=ReleaseSafe compile-room-art -- --room-art ../kit/work/build/room-art-zig ) >/dev/null

test-room-art-compiler:
	@mkdir -p kit/work/build
	@set -eu; \
		tmp=$$(mktemp -d kit/work/build/room-art-parity.XXXXXX); \
		trap 'rm -rf "$$tmp"' EXIT; \
		( $(ZIG_BUILD) -Doptimize=ReleaseSafe compile-room-art -- --room-art "../$$tmp/native" ) >/dev/null; \
		( $(ZIG_BUILD) -Doptimize=ReleaseSafe compile-room-art -- --room-art "../$$tmp/repeat" ) >/dev/null; \
		diff -r "$$tmp/native" "$$tmp/repeat"; \
		echo "PASS: native room art is deterministic"

.PHONY: battle-core-zig test-battle-core-compiler
battle-core-zig:
	@rm -rf kit/work/build/battle-core-zig
	@mkdir -p kit/work/build/battle-core-zig
	@set -eu; \
		( $(ZIG_BUILD) -Doptimize=ReleaseSafe compile-battle-core -- --battle-core ../kit/work/build/battle-core-zig ) >/dev/null

test-battle-core:
	@mkdir -p kit/work/build
	@set -eu; \
		tmp=$$(mktemp -d kit/work/build/battle-core-parity.XXXXXX); \
		trap 'rm -rf "$$tmp"' EXIT; \
		( $(ZIG_BUILD) -Doptimize=ReleaseSafe compile-battle-core -- --battle-core -- "../$$tmp/native" ) >/dev/null; \
		( $(ZIG_BUILD) -Doptimize=ReleaseSafe compile-battle-core -- --battle-core -- "../$$tmp/repeat" ) >/dev/null; \
		diff -r "$$tmp/native" "$$tmp/repeat"; \
		echo "PASS: native battle-core is deterministic"

.PHONY: battle-actors-2b1-zig test-battle-actors-2b1-compiler
battle-actors-2b1-zig:
	@rm -rf kit/work/build/battle-actors-2b1-zig
	@mkdir -p kit/work/build/battle-actors-2b1-zig
	@set -eu; \
		( $(ZIG_BUILD) -Doptimize=ReleaseSafe compile-battle-actors-2b1 -- --battle-actors-2b1 ../kit/work/build/battle-actors-2b1-zig ) >/dev/null

test-battle-actors-2b1:
	@mkdir -p kit/work/build
	@set -eu; \
		tmp=$$(mktemp -d kit/work/build/battle-actors-2b1-parity.XXXXXX); \
		trap 'rm -rf "$$tmp"' EXIT; \
		( $(ZIG_BUILD) -Doptimize=ReleaseSafe compile-battle-actors-2b1 -- --battle-actors-2b1 -- "../$$tmp/native" ) >/dev/null; \
		( $(ZIG_BUILD) -Doptimize=ReleaseSafe compile-battle-actors-2b1 -- --battle-actors-2b1 -- "../$$tmp/repeat" ) >/dev/null; \
		diff -r "$$tmp/native" "$$tmp/repeat"; \
		echo "PASS: native battle-actors-2b1 is deterministic"

.PHONY: battle-unites-2b2a-zig test-battle-unites-2b2a-compiler
battle-unites-2b2a-zig:
	@rm -rf kit/work/build/battle-unites-2b2a-zig
	@mkdir -p kit/work/build/battle-unites-2b2a-zig
	@set -eu; \
		( $(ZIG_BUILD) -Doptimize=ReleaseSafe compile-battle-unites-2b2a -- --battle-unites-2b2a ../kit/work/build/battle-unites-2b2a-zig ) >/dev/null

test-battle-unites-2b2a:
	@mkdir -p kit/work/build
	@set -eu; \
		tmp=$$(mktemp -d kit/work/build/battle-unites-2b2a-parity.XXXXXX); \
		trap 'rm -rf "$$tmp"' EXIT; \
		( $(ZIG_BUILD) -Doptimize=ReleaseSafe compile-battle-unites-2b2a -- --battle-unites-2b2a -- "../$$tmp/native" ) >/dev/null; \
		( $(ZIG_BUILD) -Doptimize=ReleaseSafe compile-battle-unites-2b2a -- --battle-unites-2b2a -- "../$$tmp/repeat" ) >/dev/null; \
		diff -r "$$tmp/native" "$$tmp/repeat"; \
		echo "PASS: native battle-unites-2b2a is deterministic"

.PHONY: battle-unites-zig test-battle-unites-compiler battle-full-zig test-battle-full-compiler
battle-unites-zig:
	@rm -rf kit/work/build/battle-unites-zig
	@mkdir -p kit/work/build/battle-unites-zig
	@set -eu; \
		( $(ZIG_BUILD) -Doptimize=ReleaseSafe compile-battle-unites -- --battle-unites ../kit/work/build/battle-unites-zig ) >/dev/null

test-battle-unites:
	@mkdir -p kit/work/build
	@set -eu; \
		tmp=$$(mktemp -d kit/work/build/battle-unites-parity.XXXXXX); \
		trap 'rm -rf "$$tmp"' EXIT; \
		( $(ZIG_BUILD) -Doptimize=ReleaseSafe compile-battle-unites -- --battle-unites -- "../$$tmp/native" ) >/dev/null; \
		( $(ZIG_BUILD) -Doptimize=ReleaseSafe compile-battle-unites -- --battle-unites -- "../$$tmp/repeat" ) >/dev/null; \
		diff -r "$$tmp/native" "$$tmp/repeat"; \
		echo "PASS: native battle-unites is deterministic"

battle-full-zig:
	@rm -rf kit/work/build/battle-full-zig
	@mkdir -p kit/work/build/battle-full-zig
	@set -eu; \
		( $(ZIG_BUILD) -Doptimize=ReleaseSafe compile-battle-full -- --battle-full ../kit/work/build/battle-full-zig ) >/dev/null

test-battle-full:
	@mkdir -p kit/work/build
	@set -eu; \
		tmp=$$(mktemp -d kit/work/build/battle-full-parity.XXXXXX); \
		trap 'rm -rf "$$tmp"' EXIT; \
		( $(ZIG_BUILD) -Doptimize=ReleaseSafe compile-battle-full -- --battle-full -- "../$$tmp/native" ) >/dev/null; \
		( $(ZIG_BUILD) -Doptimize=ReleaseSafe compile-battle-full -- --battle-full -- "../$$tmp/repeat" ) >/dev/null; \
		diff -r "$$tmp/native" "$$tmp/repeat"; \
		echo "PASS: native battle-full is deterministic"

.PHONY: field-blocker-report
field-blocker-report:
	@mkdir -p kit/work/scratch/field-blockers
	@( $(ZIG_BUILD) compile-field -- --field-blockers ../kit/work/scratch/field-blockers/field_events.json ) \
		2>kit/work/scratch/field-blockers/native.log || { cat kit/work/scratch/field-blockers/native.log; exit 1; }
	$(PYTHON) kit/tools/field_blocker_report.py

.PHONY: test-encounter-compiler
test-encounter-compiler:
	@set -eu; \
		mkdir -p kit/work/build; \
		tmp=$$(mktemp -d "$(CURDIR)/kit/work/build/.encounter-parity.XXXXXX"); \
		trap 'rm -rf "$$tmp"' EXIT; \
		( $(ZIG_BUILD) compile-encounters -- --encounters ) > "$$tmp/encounters.zon"; \
		( $(ZIG_BUILD) compile-encounters -- --encounters ) > "$$tmp/repeat.zon"; \
		( $(ZIG_BUILD) compile-encounters -- --verify-encounters "$$tmp/encounters.zon" ) >/dev/null; \
		cmp "$$tmp/encounters.zon" "$$tmp/repeat.zon"; \
		echo "PASS: native encounters ZON verifies and is deterministic"

.PHONY: test-battle-compiler test-ui-media-compiler test-spell-resource-compiler test-world-layer-compiler test-compiler-parity
test-battle-compiler: prepare
	@$(ZIG_BUILD) test-battle-sections
	@set -eu; \
		report=$$(mktemp kit/work/build/.battle-parity.XXXXXX); \
		trap 'rm -f "$$report"' EXIT; \
		image="$(DISC)"; \
		case "$$image" in ""|/*) ;; *) image="$$PWD/$$image" ;; esac; \
		if [ -n "$$image" ]; then export SUIKODEN_DISC="$$image"; fi; \
		( $(ZIG_BUILD) compile-battle-sections -- --battle-sections ) > "$$report"; \
		$(PYTHON) kit/tests/test_battle_compiler.py "$$report"

test-ui-media-compiler: prepare
	PYTHON=$(PYTHON) bash kit/tests/check_ui_media_compiler.sh

test-spell-resource-compiler: prepare
	$(PYTHON) kit/tests/test_spell_resource_compiler.py

test-world-layer-compiler: prepare
	@set -eu; \
		mkdir -p kit/work/scratch/world-layer-parity; \
		trap 'rm -rf kit/work/scratch/world-layer-parity' EXIT; \
		$(PYTHON) -c 'from PIL import Image; im = Image.open("kit/work/build/canonical/atlas.png").convert("RGBA"); assert im.size == (4096, 3572), im.size; open("kit/work/scratch/world-layer-parity/atlas.rgba", "wb").write(im.tobytes())'; \
		( $(ZIG_BUILD) compile-world-layer -- .. ../kit/work/build/canonical ../kit/work/scratch/world-layer-parity/atlas.rgba ../kit/work/scratch/world-layer-parity/native ); \
		( $(ZIG_BUILD) compile-world-layer -- .. ../kit/work/build/canonical ../kit/work/scratch/world-layer-parity/atlas.rgba ../kit/work/scratch/world-layer-parity/repeat ); \
		diff -r kit/work/scratch/world-layer-parity/native kit/work/scratch/world-layer-parity/repeat; \
		echo "PASS: native world layer is deterministic"

test-compiler-parity: test-disc-compiler test-inn-compiler test-duels-compiler test-duel-presentation-compiler test-war-rules-compiler test-war-visual-compiler test-war-text-compiler test-war-package-compiler test-items-compiler test-ledger-compiler test-gameplay-compiler test-encounter-compiler test-battle-compiler test-spell-resource-compiler test-field-compiler test-room-art-compiler test-world-layer-compiler test-battle-core-compiler test-battle-actors-2b1-compiler test-battle-unites-2b2a-compiler test-battle-unites-compiler test-battle-full-compiler test-all-audio-compilers test-ui-media-compiler
	@echo "ALL COMPILER PARITY/DETERMINISM GATES PASSED"

shop-data: prepare
	$(PYTHON) kit/tools/export_shop.py

test-room: room-assets
	$(PYTHON) kit/tests/test_first_room_export.py
	cd game && $(ZIG) build --cache-dir "$(ZIG_LOCAL_CACHE_DIR)" test

test: test-game test-kit test-world

.PHONY: check
check: canonical-assets
	git diff --check
	$(MAKE) test-ledger-compiler
	$(PYTHON) -m py_compile kit/tools/check_journey_package.py kit/tools/compose_canonical_art.py kit/tools/export_opening_profiles.py kit/tools/export_opening_field_package.py kit/tools/export_va2_battle.py kit/tests/test_campaign_docs.py kit/tests/test_runtime_boundaries.py kit/tests/test_startup_diagnostics.py kit/tools/event_vm_semantics.py kit/tools/event_vm_effects.py kit/tools/event_vm_evidence.py
	$(PYTHON) kit/tests/test_campaign_docs.py
	$(PYTHON) kit/tests/test_battle_camera_sites.py
	$(PYTHON) kit/tests/test_battle_actor_camera_scripts.py
	$(PYTHON) kit/tests/test_battle_spell_names.py
	$(PYTHON) kit/tests/test_spell_effect_sources.py
	$(PYTHON) kit/tests/test_spell_effect_entries.py
	$(PYTHON) kit/tests/test_battle_effect_vertices.py
	$(PYTHON) kit/tests/test_battle_drops.py
	$(PYTHON) kit/tests/test_spell_scene_source.py
	$(PYTHON) kit/tests/test_spell_scene_objects.py
	$(PYTHON) kit/tests/test_spell_scene_columns.py
	$(PYTHON) kit/tests/test_spell_scene_wind.py
	$(PYTHON) kit/tests/test_spell_scene_export.py
	$(PYTHON) kit/tests/test_battle_audio.py
	$(PYTHON) kit/tests/test_guardian_rule.py
	$(PYTHON) kit/tests/test_spell_effect_sweep.py
	$(PYTHON) kit/tests/test_battle_camera_ownership.py
	$(PYTHON) kit/tests/test_battle_camera_setup_table.py
	$(PYTHON) kit/tests/test_battle_camera_site_table.py
	$(PYTHON) kit/tests/test_battle_camera_consumer_scan.py
	$(PYTHON) kit/tests/test_battle_unite_camera.py
	$(PYTHON) kit/tests/test_runtime_boundaries.py
	! grep -n '/Users/' kit/tools/check_journey_package.py kit/tools/compose_canonical_art.py kit/tools/export_opening_profiles.py kit/tools/export_opening_field_package.py kit/tools/export_va2_battle.py
	$(ZIG) fmt --check game/build.zig game/build.zig.zon game/src game/tests game/assets
	cd game && $(ZIG) build test test-world test-settings test-zon-data test-compiler test-hq-launch test-hq-session test-campaign build-journey --cache-dir "$(ZIG_LOCAL_CACHE_DIR)"
	$(PYTHON) kit/tests/test_startup_diagnostics.py

.PHONY: test-simulation-replay
REPLAY_PREFIX ?= game/zig-out
test-simulation-replay:
	$(MAKE) build ZIG_BUILD_ARGS='simulation-replay --prefix "$(abspath $(REPLAY_PREFIX))"'
	$(PYTHON) kit/tests/test_simulation_replay.py
	$(PYTHON) kit/tools/check_simulation_replay.py verify --runner "$(REPLAY_PREFIX)/bin/simulation-replay"

test-game: fmt-check test-simulation-replay
	$(PYTHON) kit/tests/test_runtime_boundaries.py
	cd game && $(ZIG) build --cache-dir "$(ZIG_LOCAL_CACHE_DIR)" test --summary all

test-kit: prepare
	$(PYTHON) kit/tests/test_prepare_layout.py
	$(PYTHON) kit/tests/test_bundle_macos.py
	$(PYTHON) kit/tests/test_campaign_coverage.py
	$(PYTHON) kit/tests/test_maas_recruitment.py
	$(PYTHON) kit/tests/test_canonical_start.py
	$(PYTHON) kit/tests/test_opening_events.py
	$(PYTHON) kit/tests/test_opening_audience.py
	$(PYTHON) kit/tests/test_event_runtime_sources.py
	$(PYTHON) kit/tests/test_scene_population.py
	$(PYTHON) -B kit/tests/test_vb6_room0_population.py
	$(PYTHON) kit/tests/test_field_initializers.py
	$(PYTHON) kit/tests/test_field_party_queue.py
	$(PYTHON) kit/tests/test_field_dialogue.py
	$(PYTHON) -B kit/tests/test_field_actor_resources.py
	$(PYTHON) -B kit/tests/test_field_ordinary_track.py
	$(PYTHON) -B kit/tests/test_field_overlap.py
	$(PYTHON) -B kit/tests/test_field_scene_contexts.py
	$(PYTHON) -B kit/tests/test_vaa_field_dialogue.py
	$(PYTHON) kit/tests/test_opening_audio.py
	$(PYTHON) kit/tools/check_port_plan.py
	$(PYTHON) kit/tests/test_check_port_plan.py
	$(PYTHON) kit/tools/regress.py
	$(PYTHON) kit/tests/test_psx_vram.py
	$(PYTHON) kit/tests/test_iso_extract.py
	$(PYTHON) kit/tests/test_ikki_rules.py
	$(PYTHON) kit/tests/test_battle_picker.py
	$(PYTHON) kit/tests/test_port_battle_picker.py
	$(PYTHON) kit/tests/test_inn_export.py
	$(PYTHON) kit/tests/test_village_export.py
	$(PYTHON) kit/tests/test_shop_export.py
	$(PYTHON) kit/tests/test_consumables.py
	$(PYTHON) kit/tests/test_battle_items.py
	$(PYTHON) kit/tests/test_preparation.py
	$(PYTHON) kit/tests/test_rune_preparation.py
	$(PYTHON) kit/tests/test_magic_expansion.py
	$(PYTHON) kit/tests/test_poison_rules.py
	$(PYTHON) kit/tests/test_front_promotion.py
	$(PYTHON) kit/tests/test_passive_runes_port.py
	$(PYTHON) kit/tests/test_balloon_departure.py
	$(PYTHON) kit/tests/test_enemy_policies.py
	$(PYTHON) kit/tests/test_spell_effect_sources.py
	$(PYTHON) kit/tests/test_spell_effect_entries.py
	$(PYTHON) kit/tests/test_battle_effect_vertices.py
	$(PYTHON) kit/tests/test_battle_drops.py
	$(PYTHON) kit/tests/test_spell_scene_source.py
	$(PYTHON) kit/tests/test_spell_scene_objects.py
	$(PYTHON) kit/tests/test_spell_scene_columns.py
	$(PYTHON) kit/tests/test_spell_scene_wind.py
	$(PYTHON) kit/tests/test_spell_scene_export.py
	$(PYTHON) kit/tests/test_battle_audio.py
	$(PYTHON) kit/tests/test_guardian_rule.py
	$(PYTHON) kit/tests/test_spell_effect_sweep.py
	$(PYTHON) kit/tests/test_counter_capabilities.py
	$(PYTHON) kit/tests/test_parry_capabilities.py
	$(PYTHON) kit/tests/test_counter_actor_export.py
	$(PYTHON) kit/tests/test_strong_arm_export.py
	$(PYTHON) kit/tests/test_c_archer_program.py
	$(PYTHON) kit/tests/test_world_c_actor_export.py
	$(PYTHON) kit/tests/test_battle_sleep_lifecycle.py
	$(PYTHON) kit/tests/test_battle_status_art.py
	$(PYTHON) kit/tests/test_battle_item_actor_art.py
	$(PYTHON) kit/tests/test_enemy_magic_export.py
	$(PYTHON) kit/tests/test_physical_runes_port.py
	$(PYTHON) kit/tests/test_storage_port.py
	$(PYTHON) kit/tests/test_appraisal_port.py
	$(PYTHON) kit/tests/test_battle_trial_export.py
	$(PYTHON) kit/tests/test_demo_batch_export.py
	$(PYTHON) kit/tests/test_battle_range.py
	$(PYTHON) kit/tests/test_battle_exit.py
	$(PYTHON) kit/tests/test_battle_bribe.py
	$(PYTHON) kit/tests/test_battle_free_will_static.py
	$(PYTHON) kit/tests/test_world_b_party.py
	$(PYTHON) kit/tests/test_talisman_unite.py
	$(PYTHON) kit/tests/test_journey_battle.py
	$(PYTHON) kit/tests/test_journey_export.py
	$(PYTHON) kit/tests/test_export_manifest.py
	$(PYTHON) kit/tests/test_corpus_links.py
	$(PYTHON) kit/tests/test_registry_reconciliation.py
	$(PYTHON) kit/tools/corpus_state.py --verify
	$(PYTHON) kit/tools/manual_appendix.py --verify
	$(PYTHON) kit/tests/test_manual_links.py --strict

assets: prepare
	PYTHON=$(PYTHON) bash kit/tools/rebuild_assets.sh

BUNDLE_CONTENT ?= kit/work/build/canonical
BUNDLE_OUT ?= kit/work/build/standalone/Suikoden.app
bundle-macos:
	$(ZIG_BUILD) build-journey
	mkdir -p "$(dir $(BUNDLE_OUT))"
	$(ZIG_BUILD) bundle-macos -- "$(abspath $(BUNDLE_CONTENT))" "$(abspath $(BUNDLE_OUT))" zig-out/bin/suikoden-journey

.PHONY: test-world world-data world-battle-art
world-battle-art: prepare
	$(PYTHON) kit/tools/export_world_battle.py

world-data: prepare
	$(PYTHON) kit/tools/export_world_travel.py
	$(PYTHON) kit/tools/export_scripted_travel.py

test-world: prepare
	$(PYTHON) kit/tools/export_scripted_travel.py --check
	$(PYTHON) kit/tests/test_world_travel.py
	$(PYTHON) kit/tests/test_world_art.py
	$(PYTHON) kit/tests/test_world_battle_art.py
	$(PYTHON) kit/tests/test_world_c_battle_art.py
	cd game && $(ZIG) build --cache-dir "$(ZIG_LOCAL_CACHE_DIR)" test-world --summary all

.PHONY: world-art
world-art: prepare
	$(PYTHON) kit/tools/export_world_art.py --metadata
	$(PYTHON) kit/tools/compose_canonical_art.py --crossing-rooms kit/work/build/review/initial_island

.PHONY: test-world-pixels
test-world-pixels: world-art world-battle-art
	$(MAKE) build
	$(PYTHON) kit/tests/test_world_art.py --check-runtime
	$(PYTHON) kit/tests/test_world_battle_art.py --check-runtime

.PHONY: test-world-replay
test-world-replay:
	$(PYTHON) kit/tests/test_world_replay.py
