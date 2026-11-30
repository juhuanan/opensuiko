# Internal steps of canonical-native-candidate. Each producer inherits the same raw disc.
# With make -k, independent stages run after a failure and the package check still requires them all.
.PHONY: native-package-party native-package-services native-package-rooms native-package-battle native-package-encounters native-package-audio native-package-dice-audio native-package-battle-sfx native-package-sfx native-package-dice native-package-field native-package-duels native-package-war native-package-title native-package-movies native-package-check

native-package-party:
	cp game/assets/campaign/new_game.zon "$(NATIVE_OUT)/new_game.zon"
	mkdir "$(NATIVE_OUT)/party"
	$(NATIVE_BUILD) compile-party-package -- assets/magic_actions/ownership_bindings.json "$(NATIVE_OUT)/party"

native-package-services:
	$(NATIVE_BUILD) compile-gameplay -- --services "$(NATIVE_OUT)/services"

native-package-rooms:
	$(NATIVE_BUILD) compile-room-art -- --room-art "$(NATIVE_OUT)"

native-package-battle:
	$(NATIVE_BUILD) compile-battle-full -- --battle-full "$(NATIVE_OUT)/battle"

native-package-encounters: native-package-rooms native-package-battle
	$(NATIVE_BUILD) compile-journey-encounters -- --journey-encounters "$(NATIVE_OUT)/room.zon" assets/campaign/journey_base.zon "$(NATIVE_OUT)/battle/trial.zon" "$(NATIVE_OUT)/battle/provenance.zon" "$(NATIVE_OUT)/journey.zon"

native-package-audio:
	$(NATIVE_BUILD) compile-canonical-audio -- --canonical-audio "$(NATIVE_OUT)/audio"
	$(NATIVE_BUILD) compile-war-audio -- "$(NATIVE_OUT)/audio/war"

native-package-dice-audio:
	$(NATIVE_BUILD) compile-dice-audio -- --dice-audio "$(NATIVE_OUT)/.dice-audio"

native-package-battle-sfx:
	$(NATIVE_BUILD) compile-battle-sfx -- --battle-sfx "$(NATIVE_OUT)/.battle-sfx" --cues 0501,050c,0518,051a,051b,0570,0571,0572,1000

native-package-sfx: native-package-audio native-package-dice-audio native-package-battle-sfx
	$(NATIVE_BUILD) merge-sfx -- --merge-sfx "$(NATIVE_OUT)/.dice-audio/sfx/battle_sfx.zon" "$(NATIVE_OUT)/.battle-sfx/battle_sfx.zon" "$(NATIVE_OUT)/.merged-sfx.zon"
	mv "$(NATIVE_OUT)/.dice-audio/dice.zon" "$(NATIVE_OUT)/audio/"
	mv "$(NATIVE_OUT)/.dice-audio/"*.wav "$(NATIVE_OUT)/audio/"
	cp "$(NATIVE_OUT)/.dice-audio/sfx/"*.wav "$(NATIVE_OUT)/.battle-sfx/"*.wav "$(NATIVE_OUT)/audio/sfx/"
	mv "$(NATIVE_OUT)/.dice-audio/dice_provenance.zon" "$(NATIVE_OUT)/audio/"
	mv "$(NATIVE_OUT)/.dice-audio/sfx/battle_sfx.zon" "$(NATIVE_OUT)/audio/sfx/dice-source.zon"
	mv "$(NATIVE_OUT)/.battle-sfx/battle_sfx.zon" "$(NATIVE_OUT)/audio/sfx/battle-source.zon"
	rm "$(NATIVE_OUT)/.dice-audio/sfx/"*.wav "$(NATIVE_OUT)/.battle-sfx/"*.wav
	mv -f "$(NATIVE_OUT)/.merged-sfx.zon" "$(NATIVE_OUT)/audio/sfx/battle_sfx.zon"
	rmdir "$(NATIVE_OUT)/.dice-audio/sfx" "$(NATIVE_OUT)/.dice-audio" "$(NATIVE_OUT)/.battle-sfx"

native-package-dice:
	$(NATIVE_BUILD) compile-dice-art -- --dice-art "$(NATIVE_OUT)/dice"

# Field commands bind scenery, battle media and the merged sound-effect cues.
native-package-field: native-package-rooms native-package-battle native-package-sfx
	$(NATIVE_BUILD) compile-field -- --field "$(NATIVE_OUT)/battle/field_events.zon" "$(NATIVE_OUT)/canonical_field_art.zon" assets/campaign/field_policy.zon

native-package-duels:
	$(NATIVE_BUILD) compile-duel-presentation -- "$(NATIVE_OUT)/.duel-native"
	mv "$(NATIVE_OUT)/.duel-native/duel" "$(NATIVE_OUT)/duel"
	mv "$(NATIVE_OUT)/.duel-native/duels.zon" "$(NATIVE_OUT)/duel/"
	rmdir "$(NATIVE_OUT)/.duel-native"

native-package-war:
	$(NATIVE_BUILD) compile-war-package -- "$(NATIVE_OUT)/.war-native"
	mkdir "$(NATIVE_OUT)/war"
	mv "$(NATIVE_OUT)/.war-native/war/"*.zon "$(NATIVE_OUT)/.war-native/war/resources.bin" "$(NATIVE_OUT)/war/"
	rm "$(NATIVE_OUT)/.war-native/war/"*.zig
	rmdir "$(NATIVE_OUT)/.war-native/war" "$(NATIVE_OUT)/.war-native"

native-package-title:
	$(NATIVE_BUILD) compile-ui-media -- title "$(NATIVE_OUT)/.title-native"
	mv "$(NATIVE_OUT)/.title-native/title" "$(NATIVE_OUT)/title"
	mv "$(NATIVE_OUT)/.title-native/title-source.zon" "$(NATIVE_OUT)/title/"
	rmdir "$(NATIVE_OUT)/.title-native"

native-package-movies:
	$(NATIVE_BUILD) compile-ui-media -- movies "$(NATIVE_OUT)/.movies-native"
	mv "$(NATIVE_OUT)/.movies-native/video" "$(NATIVE_OUT)/video"
	mv "$(NATIVE_OUT)/.movies-native/movies-source.zon" "$(NATIVE_OUT)/video/"
	rmdir "$(NATIVE_OUT)/.movies-native"

native-package-check: native-package-party native-package-services native-package-encounters native-package-sfx native-package-dice native-package-field native-package-duels native-package-war native-package-title native-package-movies
	@test -z "$$(find "$(NATIVE_OUT)" -type f -name '*.json' -print)" || { echo "Canonical content must not ship JSON artifacts" >&2; exit 1; }
	$(call build_package_runtime,$(NATIVE_OUT),$(NATIVE_OUT)/.check-runtime)
	"$(NATIVE_OUT)/.check-runtime/bin/suikoden-journey" --check-content "$(NATIVE_OUT)"
	"$(NATIVE_OUT)/.check-runtime/bin/suikoden-journey" --war-check "$(NATIVE_OUT)"
	rm "$(NATIVE_OUT)/.check-runtime/bin/suikoden-journey"
	rmdir "$(NATIVE_OUT)/.check-runtime/bin" "$(NATIVE_OUT)/.check-runtime"
