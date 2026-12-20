PYTHON ?= python3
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
# external SSD when it is mounted and writable. Set ZIG_CACHE_LOCAL=1 (or omit
# external storage) to force in-repo caches immune to external drive hiccups.
ifeq ($(ZIG_CACHE_LOCAL),1)
ZIG_SSD_ROOT :=
export ZIG_GLOBAL_CACHE_DIR := $(CURDIR)/kit/work/cache/zig
ZIG_LOCAL_CACHE_DIR := $(CURDIR)/game/.zig-cache
else
ZIG_SSD_ROOT := $(shell test -d /Volumes/SSD/suikoden-cache && test -w /Volumes/SSD/suikoden-cache && echo /Volumes/SSD/suikoden-cache)
ifeq ($(ZIG_SSD_ROOT),)
export ZIG_GLOBAL_CACHE_DIR ?= $(CURDIR)/kit/work/cache/zig
ZIG_LOCAL_CACHE_DIR ?= $(CURDIR)/game/.zig-cache
else
export ZIG_GLOBAL_CACHE_DIR ?= $(ZIG_SSD_ROOT)/global
ZIG_LOCAL_CACHE_DIR ?= $(ZIG_SSD_ROOT)/cache
endif
endif
ZIG_BUILD = cd game && $(ZIG) build --cache-dir "$(ZIG_LOCAL_CACHE_DIR)"

# Disc image for native compiler targets. Empty means the compiler resolves
# it exactly like disc.py: $SUIKODEN_DISC / $SUIKODEN_ISO, then
# cwd-relative disc/ candidates.
DISC ?= $(SUIKODEN_DISC)
# Make starts in the repository root; native tools run in game/. Keep spaces
# inside a selected filename when passing it to every compiler subprocess.
root_path = $(if $(filter /%,$(firstword $(1))),$(1),$(CURDIR)/$(1))
# Set explicitly for a modified English image. Each native producer checks its sources.
ifeq ($(ALLOW_PATCHED_DISC),1)
export SUIKODEN_ALLOW_PATCHED_DISC := 1
endif
selected_disc := $(or $(DISC),$(SUIKODEN_ISO))
ifneq ($(strip $(selected_disc)),)
override SUIKODEN_DISC := $(call root_path,$(selected_disc))
export SUIKODEN_DISC
endif

.PHONY: help fmt-check prepare build test test-game test-kit test-duels test-room test-battles test-demos test-journey run-journey canonical-assets run-canonical check bundle-macos
help:
	@echo "make test-duels Run headless tests matching duel"
	@echo "make fmt-check Check Zig source formatting without changing files"
	@echo "make test-world  Headless native world/field/battle/session checks"
	@echo "make test-simulation-replay  Check public Journey input traces without disc assets"
	@echo "make test-journey  Check the connected forest episode without opening windows"
	@echo "make run-journey    Launch the existing canonical palace package"
	@echo "make check         Check formatting and load the existing canonical ZON package headlessly"
	@echo "make inspect-disc  Identify the selected PS1 release and executable pair"
	@echo "make canonical-assets  Export canonical package artifacts under kit/work/build/canonical"
	@echo "make bundle-macos      Build and bundle the macOS application"
	@echo "make test-game         Run Zig game tests only"
	@echo "make test-kit          Run Python kit boundary and diagnostic gates"
	@echo "make prepare   Restore ignored compatibility paths after checkout"
	@echo "make build     Compile the Zig + raylib game (suikoden-journey)"
	@echo "make test-demos Run headless tests matching demo"
	@echo "make test-battles Run headless tests matching battle"
	@echo "make test-room Run headless tests matching room"
	@echo "make inn-data-zig  Compile candidate inn ZON from the private disc"
	@echo "make test-inn-compiler  Compare native inn output with the tracked inn.zon"
	@echo "make test-disc-compiler  Run native disc/compiler tests and LZSS golden fixtures"
	@echo "make test-duels-compiler  Compare native duel rules ZON with tracked game/assets/duels.zon"
	@echo "make test-duel-presentation-compiler  Verify native duel presentation determinism"
	@echo "make test-war-rules-compiler  Compare native war scenarios ZON with tracked game/assets/war/scenarios.zon"
	@echo "make test-war-visual-compiler  Verify native war visual decodes are deterministic"
	@echo "make test-war-text-compiler  Verify native war text rows are deterministic"
	@echo "make test-war-package-compiler  Compare the native war package with tracked ZON artifacts"
	@echo "make test-ledger-compiler  Compare the native item identity packet with the tracked reference"
	@echo "make test-native-compiler  Run native compiler fixtures without extracting assets"
	@echo "make test-native-content   Verify pinned SHA-256 hashes of the existing ZON package"
	@echo "make test-native-field     Check a small typed field packet and its program references"
	@echo "make verify-native-field   Recompile only field events and compare the pinned digest"
	@echo "make audit-field-destinations  Check original room transfers against the existing package"
	@echo "make verify-native-rebuild  Compile once in scratch and check the pinned SHA-256 hashes"
	@echo "make test-room-art-compiler  Verify native room PNGs, atlas, room.zon and ui.zon are deterministic"
	@echo "make test-encounter-compiler  Verify native world encounter ZON determinism"
	@echo "make test-native-workflow     Check that routine targets do not rebuild assets or call Python"
	@echo "make test       Run native behavior tests without exporting assets"

fmt-check:
	$(ZIG) fmt --check game/build.zig game/build.zig.zon game/build game/src game/tests game/assets

prepare:
	$(ZIG_BUILD) prepare-layout -- ..

build:
	$(ZIG_BUILD) $(ZIG_BUILD_ARGS)

test-duels:
	$(ZIG_BUILD) -j1 test -Dtest-filter=duel

test-battles:
	$(ZIG_BUILD) -j1 test -Dtest-filter=battle

CANONICAL_CONTENT ?= kit/work/build/canonical
NATIVE_GAMEPLAY_CONTENT ?=
# Packages carrying a disc receipt supply their own embedded rules and war data.
define build_package_runtime
	@set -eu; content="$(call root_path,$(1))"; set --; \
		if [ -f "$$content/disc-source.zon" ]; then set -- "-Dpackage-content=$$content"; fi; \
		$(if $(2),set -- "$$@" --prefix "$(2)";) \
		$(ZIG_BUILD) -j1 build-journey "$$@"
endef
run-journey:
	$(call build_package_runtime,$(CANONICAL_CONTENT))
	cd game && ./zig-out/bin/suikoden-journey "$(call root_path,$(CANONICAL_CONTENT))"

canonical-assets:
	@set -eu; \
		mkdir -p kit/work/build kit/work/scratch; \
		stage=$$(mktemp -d kit/work/build/canonical-build.XXXXXX); \
		$(MAKE) canonical-native-candidate CANONICAL_NATIVE_OUT="$$stage/package"; \
		mkdir kit/work/build/.canonical-publish-lock; \
		trap 'rmdir kit/work/build/.canonical-publish-lock' EXIT; \
		if [ -e kit/work/build/canonical ] || [ -L kit/work/build/canonical ]; then \
			mv kit/work/build/canonical "$$stage/previous"; \
		fi; \
		if ! mv "$$stage/package" kit/work/build/canonical; then \
			if [ -e "$$stage/previous" ] || [ -L "$$stage/previous" ]; then \
				mv "$$stage/previous" kit/work/build/canonical; \
			fi; \
			exit 1; \
		fi; \
		if [ -e "$$stage/previous" ] || [ -L "$$stage/previous" ]; then \
			echo "Previous generated package retained at $$stage/previous"; \
		else rmdir "$$stage"; fi

# Add Japanese field text and its font to a private copy of the playable campaign.
.PHONY: japanese-field-package
japanese-field-package:
	@set -eu; \
		source="$(call root_path,$(CANONICAL_CONTENT))"; \
		test -f "$$source/battle/field_events.zon"; \
		mkdir -p kit/work/scratch/tmp; \
		stage=$$(mktemp -d "$(CURDIR)/kit/work/scratch/tmp/japanese-field.XXXXXX"); \
		cp -RL "$$source/." "$$stage"; \
		rm -f "$$stage/field/localization.zon"; \
		( $(ZIG_BUILD) compile-field -- --japanese-field-index "../kit/data/catalogs/japan_field_bindings.zon" \
			"$$stage/battle/field_events.zon" "$$stage/field/japanese-dialogue.zon" ); \
		echo "Japanese field package: $$stage"

run-canonical: run-journey

# Fresh headless package qualification; no Python tools or prebuilt journey
# assets participate. Used directly for probes and by canonical-assets.
CANONICAL_NATIVE_OUT ?= kit/work/scratch/canonical-native
NATIVE_OUT := $(call root_path,$(CANONICAL_NATIVE_OUT))
NATIVE_BUILD = $(ZIG_BUILD) -Doptimize=ReleaseSafe
.PHONY: inspect-disc canonical-native-candidate
# PATCH accepts one supplied patch and uses a private temporary image.
ifneq ($(strip $(PATCH)),)
inspect-disc canonical-native-candidate export-item-translation export-translation:
	@$(PYTHON) kit/tools/with_disc_patch.py "$(call root_path,$(DISC))" "$(call root_path,$(PATCH))" $(MAKE) $@
else
inspect-disc:
	@$(NATIVE_BUILD) inspect-disc

canonical-native-candidate:
	@case "$$(cd "$$(dirname "$(NATIVE_OUT)")" && pwd -P)/" in \
		"$$(cd kit/work/scratch && pwd -P)/"*|"$$(cd kit/work/build && pwd -P)/"*) ;; \
		*) echo "Native output must be a new directory under kit/work/scratch or kit/work/build" >&2; exit 1;; \
	esac
	mkdir "$(NATIVE_OUT)"
	@set -eu; \
		image=$$($(NATIVE_BUILD) inspect-disc -- --select "$(NATIVE_OUT)/disc-source.zon"); \
		$(MAKE) -j1 -f Makefile -f kit/tools/native-package.mk native-package-check DISC="$$image"

# Write one authored pack for the specified private base field packet.
export-item-translation:
	@test -n "$(TRANSLATION_OUT)" || { echo 'Set TRANSLATION_OUT to the output .zon file' >&2; exit 1; }
	@$(ZIG_BUILD) compile-field -- --export-item-translation "$(call root_path,$(CANONICAL_CONTENT))/battle/field_events.zon" "$(call root_path,$(TRANSLATION_OUT))" $(if $(CHARMAP),"$(call root_path,$(CHARMAP))")
TRANSLATION_REFERENCE ?= disc/Suikoden (v1.1).bin
export-translation:
	@test -n "$(CHARMAP)" && test -n "$(TRANSLATION_OUT)" || { echo 'Set CHARMAP and TRANSLATION_OUT' >&2; exit 1; }
	@$(ZIG_BUILD) compile-field -- --export-translation "$(call root_path,$(CANONICAL_CONTENT))/battle/field_events.zon" "$(call root_path,$(TRANSLATION_OUT))" "$(call root_path,$(CHARMAP))" "$(call root_path,$(TRANSLATION_REFERENCE))"
endif
.PHONY: export-translation export-item-translation

test-journey:
	$(ZIG_BUILD) -j1 test -Dtest-filter=Journey

test-demos:
	$(ZIG_BUILD) -j1 test -Dtest-filter=demo

test-room:
	$(ZIG_BUILD) -j1 test -Dtest-filter=room

test: test-game

.PHONY: check check-native-package test-native-content test-native-field verify-native-field verify-native-rebuild test-native-workflow
check: fmt-check test-native-workflow test-native-content test-native-field check-native-package
	git diff --check

test-native-content:
	@test -f "$(CANONICAL_CONTENT)/battle/field_events.zon" || { \
		echo 'No native package found. Run make canonical-assets explicitly or set CANONICAL_CONTENT.' >&2; exit 1; \
	}
	@test -z "$$(find -L "$(CANONICAL_CONTENT)" -type f -name '*.json' -print)" || { \
		echo 'Unexpected JSON files in the native package.' >&2; exit 1; \
	}
	@cd "$(CANONICAL_CONTENT)" && shasum -a 256 --quiet -c "$(CURDIR)/game/native-content.sha256"
	@for stage in logo opening attract; do for ext in sjv wav; do \
		file="$(CANONICAL_CONTENT)/video/$$stage.$$ext"; \
		test -s "$$file" || { echo "Missing movie resource: $$file" >&2; exit 1; }; \
	done; done
	@if [ -n "$(NATIVE_GAMEPLAY_CONTENT)" ]; then \
		cd "$(NATIVE_GAMEPLAY_CONTENT)" && shasum -a 256 --quiet -c "$(CURDIR)/game/native-gameplay.sha256"; \
	fi
	@echo 'PASS: native ZON and media sample digests match'

test-native-field:
	$(ZIG_BUILD) -j1 test-native-field

.PHONY: audit-field-destinations
audit-field-destinations:
	@$(NATIVE_BUILD) -j1 audit-field-destinations -- "$(abspath $(CANONICAL_CONTENT))"

verify-native-field:
	@set -eu; mkdir -p kit/work/scratch/tmp; \
		stage=$$(mktemp -d "$(CURDIR)/kit/work/scratch/tmp/native-field.XXXXXX"); \
		trap 'rm -rf "$$stage"' EXIT; \
		echo "Native field candidate: $$stage/field_events.zon"; \
		( $(NATIVE_BUILD) -j1 compile-field -- --field "$$stage/field_events.zon" \
			"$(abspath $(CANONICAL_CONTENT))/canonical_field_art.zon" assets/campaign/field_policy.zon ); \
		expected=$$(awk '$$2 == "battle/field_events.zon" { print $$1 }' game/native-content.sha256); \
		test -n "$$expected"; \
		printf '%s  %s\n' "$$expected" "$$stage/field_events.zon" | shasum -a 256 -c

# Produce a fresh candidate once, only on request; neither publish it nor
# rewrite the checked-in digests.
verify-native-rebuild:
	@set -eu; mkdir -p kit/work/scratch/tmp; \
		stage=$$(mktemp -d kit/work/scratch/tmp/native-content.XXXXXX); \
		trap 'rm -rf "$$stage"' EXIT; \
		echo "Native candidate: $$stage/package"; \
		$(MAKE) canonical-native-candidate CANONICAL_NATIVE_OUT="$$stage/package"; \
		( $(ZIG_BUILD) -j1 compile-gameplay -- --all "../$$stage/gameplay" ); \
		$(MAKE) test-native-content CANONICAL_CONTENT="$$stage/package" NATIVE_GAMEPLAY_CONTENT="$$stage/gameplay"

check-native-package:
	@test -f "$(CANONICAL_CONTENT)/room.zon" || { \
		echo 'No native package found. Run make canonical-assets explicitly or set CANONICAL_CONTENT.' >&2; exit 1; \
	}
	$(call build_package_runtime,$(CANONICAL_CONTENT))
	game/zig-out/bin/suikoden-journey --check-content "$(call root_path,$(CANONICAL_CONTENT))"
	game/zig-out/bin/suikoden-journey --war-check "$(call root_path,$(CANONICAL_CONTENT))"

test-native-workflow:
	sh kit/tests/test_native_workflow.sh

.PHONY: test-simulation-replay
REPLAY_PREFIX ?= game/zig-out
test-simulation-replay:
	$(MAKE) build ZIG_BUILD_ARGS='simulation-replay --prefix "$(abspath $(REPLAY_PREFIX))"'
	@set -eu; fixtures=game/tests/fixtures/simulation; \
		for run in 1 2; do \
			for scenario in field battle script; do \
				"$(REPLAY_PREFIX)/bin/simulation-replay" --verify "$$fixtures/world.zon" "$$fixtures/$$scenario.replay.zon" "$$fixtures/$$scenario.expected.zon"; \
			done; \
		done

test-game: fmt-check test-native-workflow
	$(ZIG_BUILD) -j1 test --summary all

test-kit:
	$(PYTHON) kit/tests/test_runtime_boundaries.py
	$(PYTHON) kit/tests/test_startup_diagnostics.py

BUNDLE_CONTENT ?= kit/work/build/canonical
BUNDLE_OUT ?= kit/work/build/standalone/Suikoden.app
OPENSUIKO_APP_OUT ?= kit/work/scratch/universal-app/OpenSuiko.app
bundle-macos:
	$(call build_package_runtime,$(BUNDLE_CONTENT))
	mkdir -p "$$(dirname "$(BUNDLE_OUT)")"
	$(ZIG_BUILD) bundle-macos -- "$(call root_path,$(BUNDLE_CONTENT))" "$(call root_path,$(BUNDLE_OUT))" zig-out/bin/suikoden-journey

.PHONY: bundle-opensuiko
bundle-opensuiko:
	$(ZIG_BUILD) build-suite -Doptimize=ReleaseSafe
	mkdir -p "$$(dirname "$(OPENSUIKO_APP_OUT)")"
	rm -rf "$(OPENSUIKO_APP_OUT)"
	$(ZIG_BUILD) bundle-macos -- --universal "$(call root_path,$(OPENSUIKO_APP_OUT))" zig-out/bin assets

.PHONY: test-world clean-scratch
test-world:
	$(ZIG_BUILD) -j1 test-world --summary all

# Safely remove temporary test/build scratch and rotate local game/.zig-cache
# without touching kit/work/cache/toolchains/, kit/work/accepted/, or user saves.
clean-scratch:
	@set -eu; \
		rm -rf kit/work/scratch/tmp game/.zig-cache; \
		find kit/work -maxdepth 1 -type d -name '*.*' -exec rm -rf {} +; \
		find kit/work/scratch -maxdepth 1 -type d -name '*.*' -exec rm -rf {} + 2>/dev/null || true; \
		find kit/work/build -maxdepth 1 -type d -name '*.*' -exec rm -rf {} + 2>/dev/null || true; \
		echo "Cleaned temporary scratch and rotated game/.zig-cache (preserved kit/work/cache/toolchains and user saves)."

include $(dir $(firstword $(MAKEFILE_LIST)))kit/tools/native-compiler.mk
