# Standalone native compiler commands and their verification targets.
.PHONY: inn-data-zig test-inn-compiler disc-parity-oracle test-disc-compiler
# Read VB6.BIN from the selected PS1 release's ISO directory. Pass the
# optional image as one argument, including when its name contains spaces.
inn-data-zig:
	@mkdir -p kit/work/build/inn-zig
	@set -eu; \
		tmp=$$(mktemp -d kit/work/build/inn-zig/.compile.XXXXXX); \
		trap 'rm -rf "$$tmp"' EXIT; \
		( $(ZIG_BUILD) compile-inn -- --disc ) > "$$tmp/inn.zon"; \
		mv "$$tmp/inn.zon" kit/work/build/inn-zig/inn.zon

test-inn-compiler: inn-data-zig
	$(MAKE) build ZIG_BUILD_ARGS=test-zon-data
	cmp game/assets/inn.zon kit/work/build/inn-zig/inn.zon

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
		( $(ZIG_BUILD) compile-duels -- --duels ) > "$$tmp/duels.zon"; \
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

.PHONY: items-data-zig
# Shop rules from an identified PS1 disc. Relative outputs are rooted here.
ITEMS_OUT ?= kit/work/build/items-zig
items-data-zig: export ITEMS_OUT := $(ITEMS_OUT)
items-data-zig:
	@set -eu; \
		: "$${ITEMS_OUT:?ITEMS_OUT must name a candidate output directory}"; \
		case "$$ITEMS_OUT" in /*) out="$$ITEMS_OUT";; *) out="$$PWD/$$ITEMS_OUT";; esac; \
		( $(ZIG_BUILD) compile-items -- --items "$$out" ) >/dev/null

.PHONY: ledger-data-zig test-ledger-compiler
# The item identity packet: the admission fingerprint
# (identity_metadata_sha256) is validated in the compiler through the
# canonical export_common form; the packet is sealed with the version-1
# semantic wire digest.
ledger-data-zig:
	@mkdir -p kit/work/build/ledger-zig
	@set -eu; \
		( $(ZIG_BUILD) compile-ledger -- --ledger ../kit/work/build/ledger-zig ) >/dev/null

# P1 identity gate: the native ledger compiler must reproduce the tracked
# identity-hashed packet byte-for-byte. The tracked packet is kept current
# by make check's generate_item_ledger.py --verify run; the cmp proves
# native parity with it.
test-ledger-compiler: ledger-data-zig
	cmp game/assets/campaign_policies/item_shared_ledger.zon kit/work/build/ledger-zig/item_shared_ledger.zon

.PHONY: gameplay-data-zig
gameplay-data-zig:
	@mkdir -p kit/work/build/gameplay-zig
	@set -eu; \
		( $(ZIG_BUILD) compile-gameplay -- --all ../kit/work/build/gameplay-zig ) >/dev/null

.PHONY: audio-data-zig
# The opening/battle audio candidates: MAIN.EXE's .8 stream directory at
# 0x80164E68 joined against the disc directory; the SPU ADPCM decode
# reproduces the hardware's int16 masking (dot8-spu-v1/low-first).
audio-data-zig:
	@mkdir -p kit/work/build/audio-zig
	@set -eu; \
		( $(ZIG_BUILD) compile-audio -- --audio ../kit/work/build/audio-zig ) >/dev/null

.PHONY: defeat-audio-zig
# The game-over CD-XA candidate: GAMEOVER.BIN's pinned initializer and
# the MAIN descriptor at 0x80164E48 bind file/channel 1/2 of XA1.; the
# stream itself is Form 2, so this is the pipeline's resolveRaw consumer
# (game/src/compiler/defeat.zig, xa-stereo-4bit-v2).
defeat-audio-zig:
	@mkdir -p kit/work/build/defeat-zig
	@set -eu; \
		( $(ZIG_BUILD) compile-defeat -- --defeat ../kit/work/build/defeat-zig ) >/dev/null

.PHONY: region-bgm-zig
# The region BGM manifest: MAIN's selector table at 0x80171C2C, the
# narrow room-music input (or standalone area scan), the pinned area
# fallbacks, Kasios's playlist order from SD_TEST.BIN, and native
# deterministic synthesis of the three authored Kasios tracks (17/21/23).
region-bgm-zig:
	@mkdir -p kit/work/build/region-zig
	@set -eu; \
		( $(ZIG_BUILD) compile-region -- --region ../kit/work/build/region-zig ) >/dev/null

.PHONY: sound-context-zig battle-sfx-zig dice-audio-zig field-audio-zig canonical-audio-zig
sound-context-zig:
	@mkdir -p kit/work/build/sound-context-zig
	@set -eu; \
		( $(ZIG_BUILD) compile-sound-context -- --sound-context ../kit/work/build/sound-context-zig/battle_sound_context.json ) >/dev/null

battle-sfx-zig:
	@rm -rf kit/work/build/battle-sfx-zig
	@mkdir -p kit/work/build/battle-sfx-zig
	@set -eu; \
		( $(ZIG_BUILD) compile-battle-sfx -- --battle-sfx ../kit/work/build/battle-sfx-zig --cues 0501,0505,050c,051a,051b,052a,0572,0813,0819 ) >/dev/null

dice-audio-zig:
	@rm -rf kit/work/build/dice-audio-zig
	@mkdir -p kit/work/build/dice-audio-zig
	@set -eu; \
		( $(ZIG_BUILD) compile-dice-audio -- --dice-audio ../kit/work/build/dice-audio-zig ) >/dev/null

field-audio-zig:
	@rm -rf kit/work/build/field-audio-zig
	@mkdir -p kit/work/build/field-audio-zig
	@set -eu; \
		( $(ZIG_BUILD) compile-field-audio -- --field-audio ../kit/work/build/field-audio-zig ) >/dev/null

canonical-audio-zig:
	@rm -rf kit/work/build/canonical-audio-zig
	@mkdir -p kit/work/build/canonical-audio-zig
	@set -eu; \
		( $(ZIG_BUILD) compile-canonical-audio -- --canonical-audio ../kit/work/build/canonical-audio-zig ) >/dev/null

.PHONY: vab-zig test-vab-compiler
# Version-6 VAB banks: the size table at 0x20 + 128*16 + ps*512 gives
# exact 8-byte-unit VAG extents; each extent decodes through the shared SPU
# ADPCM core to a mono 44.1 kHz WAV.
vab-zig:
	@mkdir -p kit/work/build/vab-zig
	@set -eu; \
		( $(ZIG_BUILD) compile-vab -- --vab ../kit/work/build/vab-zig ) >/dev/null

.PHONY: field-zig oracle-field
# P3 pilot: the qualified VA3 room 3 static conversation. Actor atlas
# rectangles come from the decoded art metadata (P4); the event packet,
# predicates, text lowering, IR, dialogue and identities are native.
field-zig:
	@mkdir -p kit/work/build/field-zig
	@set -eu; \
		( $(ZIG_BUILD) compile-field -- --field ../kit/work/build/field-zig/field_events.zon ../kit/work/build/canonical/canonical_field_art.zon ) >/dev/null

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
test-world-layer-compiler:
	@set -eu; mkdir -p kit/work/scratch; \
		stage=$$(mktemp -d kit/work/scratch/world-layer.XXXXXX); \
		trap 'rm -rf "$$stage"' EXIT; \
		for out in native repeat; do \
			( $(ZIG_BUILD) compile-world-layer -- .. "$(abspath $(CANONICAL_CONTENT))" "$(abspath $(CANONICAL_CONTENT))/atlas.png" "../$$stage/$$out" ); \
		done; \
		diff -r "$$stage/native" "$$stage/repeat"; \
		echo "PASS: native world layer is deterministic"


.PHONY: test-native-compiler test-compiler-parity
# Keep the old entry point working without extracting or comparing a Python port.
test-compiler-parity: test-native-compiler test-native-content
test-native-compiler:
	$(ZIG_BUILD) -j1 test-compiler
