# Opt-in Python research, exports and reference checks.
duel-assets: prepare
	$(PYTHON) kit/tools/export_duels.py

.PHONY: oracle-duels
oracle-duels: duel-assets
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

.PHONY: oracle-battles
oracle-battles: battle-assets
	$(PYTHON) kit/tests/test_battle_trial_export.py
	cd game && $(ZIG) build --cache-dir "$(ZIG_LOCAL_CACHE_DIR)" test

journey-assets: prepare
	$(PYTHON) kit/tools/regress.py
	$(PYTHON) kit/tools/export_journey.py
	$(PYTHON) kit/tools/export_world_battle.py --region c-actors

opening-audio:
	$(PYTHON) kit/tools/export_opening_audio.py

.PHONY: oracle-journey
oracle-journey:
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

.PHONY: oracle-demos
oracle-demos: demo-assets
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

disc-parity-oracle: prepare
	$(PYTHON) kit/tools/export_disc_parity.py

# P2 VAB/VAG foundation gate: the independent Python oracle regenerates
# all three banks from the disc and compares every WAV byte-for-byte.
test-vab-compiler: vab-zig
	$(PYTHON) kit/tests/test_vab_compiler.py kit/work/build/vab-zig

# Intentionally no dependency on a producer. Use frozen legacy JSON only.
ORACLE_FIELD_PACKET ?=
ORACLE_FIELD_ROOM ?=
oracle-field:
	@test -f "$(ORACLE_FIELD_PACKET)" && test -f "$(ORACLE_FIELD_ROOM)" || { \
		echo 'Set ORACLE_FIELD_PACKET and ORACLE_FIELD_ROOM to legacy JSON inputs.' >&2; exit 1; \
	}
	$(PYTHON) archive/oracles/test_field_compiler.py "$(ORACLE_FIELD_PACKET)" "$(ORACLE_FIELD_ROOM)"

.PHONY: field-blocker-report
field-blocker-report:
	@mkdir -p kit/work/scratch/field-blockers
	@( $(ZIG_BUILD) compile-field -- --field-blockers ../kit/work/scratch/field-blockers/field_events.json ) \
		2>kit/work/scratch/field-blockers/native.log || { cat kit/work/scratch/field-blockers/native.log; exit 1; }
	$(PYTHON) kit/tools/field_blocker_report.py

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

shop-data: prepare
	$(PYTHON) kit/tools/export_shop.py

.PHONY: oracle-room
oracle-room: room-assets
	$(PYTHON) kit/tests/test_first_room_export.py
	cd game && $(ZIG) build --cache-dir "$(ZIG_LOCAL_CACHE_DIR)" test

# Research checks are opt-in; they do not qualify a native package.
oracle-audit: check-research test-kit
check-research:
	git diff --check
	$(PYTHON) -m py_compile kit/tools/check_journey_package.py kit/tools/compose_canonical_art.py kit/tools/export_opening_profiles.py kit/tools/export_opening_field_package.py kit/tools/export_va2_battle.py kit/tests/test_runtime_boundaries.py kit/tests/test_startup_diagnostics.py kit/tools/event_vm_semantics.py kit/tools/event_vm_effects.py kit/tools/event_vm_evidence.py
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

world-battle-art: prepare
	$(PYTHON) kit/tools/export_world_battle.py

world-data: prepare
	$(PYTHON) kit/tools/export_world_travel.py
	$(PYTHON) kit/tools/export_scripted_travel.py

.PHONY: oracle-world
oracle-world: prepare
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

.PHONY: oracle-world-replay
oracle-world-replay:
	$(PYTHON) archive/oracles/test_world_replay.py
