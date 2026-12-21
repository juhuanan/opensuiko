#!/usr/bin/env python3
"""Check the runtime, platform, and content compiler import boundaries."""
import re
from collections.abc import Iterator
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
GAME = ROOT / "game"
RUNTIME = GAME / "src"

# Keep the external API at these adapters. Draw-list models such as world_view
# and war_view are headless and can be consumed on either side of this boundary.
RAYLIB_FILES = frozenset("""
    platform/audio_player.zig battle/battle_effect_palette.zig battle/battle_ground_view.zig
    battle/battle_spell_view.zig battle/battle_trial_view.zig battle/battle_world_view.zig
    platform/completed_canvas.zig
    platform/controller_platform.zig dice/dice_view.zig field/field_view.zig platform/item_overload_view.zig
    journey/journey_frame.zig journey/journey_frame/atlas_checks.zig journey/journey_frame/input.zig
    journey/journey_frame/render.zig journey/journey_frame/render_modes.zig journey/journey_frame/resources.zig journey/journey_frame/s2_views.zig journey/journey_main.zig
    manager/gui.zig manager/manager_main.zig manager/playground_view.zig manager/rip_tab.zig manager/tabs.zig
    platform/menu_view.zig platform/movie_player.zig platform/party_view.zig platform_views.zig platform/post_shader.zig platform/raylib_app.zig platform/settings_platform.zig
    platform/side_game_view.zig platform/title_view.zig platform/ui.zig war/war_audio_platform.zig
    war/war_mode.zig war/war_view_platform.zig
""".split())

# Skip comments and quoted literals so source examples cannot introduce a dependency.
IMPORT_TOKEN = re.compile(r'''//[^\n]*|\\\\[^\n]*|"(?:\\.|[^"\\\n])*"|'(?:\\.|[^'\\\n])*'|@import\b|[()]''')


def imports(source: Path) -> Iterator[str]:
    tokens = (token for token in IMPORT_TOKEN.findall(source.read_text()) if not token.startswith(('//', '\\\\')))
    for token in tokens:
        if token == '@import':
            opening, name, closing = next(tokens, ''), next(tokens, ''), next(tokens, '')
            assert opening == '(' and name.startswith('"') and closing == ')', f'{source}: expected literal Zig import'
            yield name[1:-1]


def registered_modules() -> dict[str, Path]:
    sources = [GAME / 'build.zig', *sorted((GAME / 'build').glob('*.zig'))]
    registry = '\n'.join(p.read_text() for p in sources if p.exists())
    entries = re.findall(r'^\s*\.\{\s*"([^"]+)",\s*"((?:src|assets|tests)/[^"]+\.zig)"', registry, re.MULTILINE)
    modules = {name: GAME / path for name, path in entries}
    for name, path in re.findall(r'\br\.add\("([^"]+)",\s*"((?:src|assets|tests)/[^"]+\.zig)"', registry):
        modules.setdefault(name, GAME / path)
    for alias, module in re.findall(r'\br\.bind\("([^"]+)",\s*"([^"]+)"\)', registry):
        modules[alias] = modules[module]
    # `addData` modules are generated asset wrappers, not source modules.
    for name, path in re.findall(r'\.\{\s*"([^"]+)",\s*"(assets/[^"]+\.zig)"\s*\}', registry):
        modules.setdefault(name, GAME / path)
    for name, path in re.findall(r'\br\.addData\("([^"]+)",\s*b\.path\("((?:src|assets)/[^"]+\.zig)"\)\)', registry):
        modules.setdefault(name, GAME / path)
    for name, filename in re.findall(r'\br\.addData\("([^"]+)",\s*rules_dir\.path\(b,\s*"([^"]+\.zig)"\)\)', registry):
        modules.setdefault(name, GAME / 'assets' / filename)
    modules.setdefault('war_data', GAME / 'assets/war/resources.zig')
    modules.setdefault('war_scenarios_data', GAME / 'assets/war/scenarios.zig')
    modules.setdefault('war_manifest_data', GAME / 'assets/war/content_manifest.zig')
    return modules


def dependency_paths(entry: Path, modules: dict[str, Path]) -> Iterator[tuple[Path, ...]]:
    """Yield one import chain from entry to each reachable source or raylib."""
    pending = [(entry,)]
    seen = {entry}
    while pending:
        chain = pending.pop()
        for name in imports(chain[-1]):
            if name in {'std', 'builtin', 'root', 'compiled_disc'} or name.endswith('.zon'):
                continue
            if name == 'raylib':
                target = GAME / 'raylib'
            elif name.endswith('.zig'):
                target = (chain[-1].parent / name).resolve()
            else:
                assert name in modules, f'{chain[-1]}: unresolved Zig module {name!r}'
                target = modules[name]
            if target in seen:
                continue
            seen.add(target)
            path = (*chain, target)
            yield path
            if name != 'raylib':
                pending.append(path)


def show_chain(chain: tuple[Path, ...]) -> str:
    return ' -> '.join(str(path.relative_to(ROOT)) for path in chain)


def test_raylib_imports_stay_in_platform_adapters() -> None:
    for source in sorted(RUNTIME.rglob('*.zig')):
        if 'raylib' in imports(source):
            assert source.relative_to(RUNTIME).as_posix() in RAYLIB_FILES, f'{source}: raylib belongs in platform adapters'


def test_headless_runtime_cannot_reach_the_platform() -> None:
    modules = registered_modules()
    platform = {RUNTIME / name for name in RAYLIB_FILES} | {GAME / 'raylib'}
    for name in ('journey', 'journey_boot', 'field', 'battle', 'event_runtime'):
        for chain in dependency_paths(modules[name], modules):
            assert chain[-1] not in platform, show_chain(chain)


def test_runtime_cannot_reach_build_tools() -> None:
    modules = registered_modules()
    entries = [RUNTIME / 'journey/journey_main.zig', *(modules[name] for name in ('journey_boot', 'journey_frame', 'journey_persistence', 'war_mode'))]
    for entry in entries:
        for chain in dependency_paths(entry, modules):
            target = chain[-1]
            assert not target.is_relative_to(RUNTIME / 'compiler') and not target.is_relative_to(GAME / 'tests/reference'), show_chain(chain)


def test_native_compiler_uses_only_compiler_and_content_schema_code() -> None:
    modules = registered_modules()
    for chain in dependency_paths(RUNTIME / 'compiler/main.zig', modules):
        allowed = {RUNTIME / name for name in ('field/field_events.zig', 'event_runtime.zig', 'field/scene_population.zig', 'world/route_coordinates.zig', 'field/field.zig', 'core/zon_load.zig', 'dice/dice_presentation.zig', 'core/audio_route.zig', 'war/war_sound.zig', 'battle_systems/character_ids.zig')} | {GAME / 'assets/compiler_provenance.zig'}
        assert any(chain[-1].is_relative_to(RUNTIME / folder) for folder in ('compiler', 'content')) or any(path in allowed for path in chain), show_chain(chain)


def test_launcher_cannot_reach_chapter_evidence() -> None:
    modules = registered_modules()
    assert 'final_assets' not in modules
    evidence = {modules['middle_assets']}
    for chain in dependency_paths(RUNTIME / 'journey/journey_main.zig', modules):
        target = chain[-1]
        assert target not in evidence and not target.is_relative_to(GAME / 'tests/evidence'), show_chain(chain)


def test_campaign_runtime_cannot_reach_legacy_opening_scene() -> None:
    modules = registered_modules()
    assert not (
        {
            'opening',
            'opening_audience',
            'opening_events',
            'opening_records',
            'opening_event_adapter',
            'opening_party',
            'room2_text',
            'chapters',
            'draw_record_queue',
            'opening_event_data',
            'field_text_data',
            'final_assets',
        }
        & modules.keys()
    )
    forbidden = {modules[name] for name in ('opening_assets', 'opening_data')}
    for entry in (RUNTIME / 'journey/journey_main.zig', modules['journey'], modules['journey_boot']):
        for chain in dependency_paths(entry, modules):
            assert chain[-1] not in forbidden and not chain[-1].is_relative_to(RUNTIME / 'opening'), show_chain(chain)


def test_runtime_cannot_reach_room2_json_witness_loaders() -> None:
    modules = registered_modules()
    assert not ({'room2_text', 'field_text_data'} & modules.keys())
    retired = GAME / 'assets/campaign/field_text_data.zig'
    for entry in (RUNTIME / 'journey/journey_main.zig', modules['journey'], modules['journey_boot'], modules['field_events']):
        for chain in dependency_paths(entry, modules):
            assert chain[-1] != retired, show_chain(chain)


def test_canonical_setup_does_not_use_legacy_json_inputs() -> None:
    owners = {
        'journey/journey_boot.zig': ('Bundle.load(', 'verifyLegacyPackage(', 'legacyStateDirectory('),
        'platform/audio_player.zig': ('route.readManifest(',),
        '../tests/combat_systems/fixtures.zig': ('.json',),
        'battle_systems/host.zig': ('spells_mod.asset.json', 'outcomes_data.json'),
        'battle_systems/unite/root.zig': ('data.unite_catalogue_json)',),
        'hq/host.zig': ('stages_data.stages_json', 'windows_data.json', 'roster_data.json', 'services_data.json'),
        'hq/launch.zig': ('roster_data.json',),
        'field/field_battle_rooms/loader.zig': ('data.queues_json',),
        'compiler/main.zig': ('combat_systems/pose_families.json', 'item_shared_ledger.json'),
        'saves/settings.zig': ('std.json',),
    }
    for path, disallowed in owners.items():
        text = (RUNTIME / path).read_text()
        for reference in disallowed:
            assert reference not in text, f'{path}: canonical setup references {reference}'


def test_shared_dialogue_and_dice_do_not_depend_on_audience_scene() -> None:
    modules = registered_modules()
    forbidden = {modules[name] for name in ('opening_assets', 'audience_data')}
    entries = (modules['field_dialogue'], modules['dice_presentation'], RUNTIME / 'dice/dice_entry.zig', RUNTIME / 'dice/dice_result.zig')
    for entry in entries:
        for chain in dependency_paths(entry, modules):
            assert chain[-1] not in forbidden, show_chain(chain)


def test_field_code_does_not_import_audience_scene_or_opening_records() -> None:
    modules = registered_modules()
    forbidden = {modules[name] for name in ('opening_assets', 'opening_data')}
    for name in ('field_motion', 'field_actors', 'field_events', 'field_party', 'travel'):
        for chain in dependency_paths(modules[name], modules):
            assert chain[-1] not in forbidden, show_chain(chain)


def test_launcher_has_no_runtime_merge_fallback() -> None:
    text = (RUNTIME / "journey/journey_main.zig").read_text()
    assert "mergeOpeningRooms" not in text
    assert "opening/scene.json" not in text


def test_menus_use_the_source_window_not_the_prototype_panel() -> None:
    menu = (ROOT / "game/src/platform/menu_view.zig").read_text()
    title = (ROOT / "game/src/platform/title_view.zig").read_text()
    assert "context.window(rect.x, rect.y, rect.w, rect.h)" in menu
    assert "ui.panel" not in menu
    assert "context.window(40, 54, 560, 370)" in title


def test_party_catalogue_is_separate_from_roster() -> None:
    session = (ROOT / "game/src/party_session/session.zig").read_text()
    catalogue = (ROOT / "game/src/party_session/catalogue.zig").read_text()
    assert "pub const Catalogue" not in session
    assert "pub const Catalogue" in catalogue
    assert '@import("catalogue.zig")' in session


def test_character_preparation_does_not_reach_battle_state_or_persistence() -> None:
    modules = registered_modules()
    forbidden = {modules[name] for name in ('battle', 'journey', 'journey_save', 'save_file')}
    for name in ('character', 'party_session', 'recruitment', 'item_ledger'):
        for chain in dependency_paths(modules[name], modules):
            assert chain[-1] not in forbidden, show_chain(chain)


def test_roster_changes_and_battle_retry_do_not_reach_save_code() -> None:
    modules = registered_modules()
    forbidden = {modules[name] for name in ('journey_save', 'save_file')}
    for name in ('journey_roster', 'journey_battle'):
        for chain in dependency_paths(modules[name], modules):
            assert chain[-1] not in forbidden, show_chain(chain)


if __name__ == "__main__":
    tests = [(name, fn) for name, fn in sorted(globals().items()) if name.startswith("test_") and callable(fn)]
    failed = 0
    for name, fn in tests:
        try:
            fn()
        except Exception as exc:  # noqa: BLE001
            failed += 1
            print("FAIL %s: %s: %s" % (name, type(exc).__name__, exc))
        else:
            print("ok   %s" % name)
    print("\n%d passed, %d failed" % (len(tests) - failed, failed))
    raise SystemExit(1 if failed else 0)
