from __future__ import annotations

import hashlib
import re
from pathlib import Path

import pytest
from lupa.luajit21 import LuaRuntime


ROOT = Path(__file__).resolve().parents[1]
LANG_ROOT = ROOT / "buffbot" / "lang"
LOC_PATH = ROOT / "buffbot" / "BfBotLoc.lua"
MAIN_PATH = ROOT / "buffbot" / "M_BfBot.lua"
DEPLOY_PATH = ROOT / "tools" / "deploy.sh"
TP2_PATH = ROOT / "buffbot" / "setup-buffbot.tp2"
PERSIST_PATH = ROOT / "buffbot" / "BfBotPer.lua"
EXEC_PATH = ROOT / "buffbot" / "BfBotExe.lua"
INNATE_PATH = ROOT / "buffbot" / "BfBotInn.lua"
UI_PATH = ROOT / "buffbot" / "BfBotUI.lua"
THEME_PATH = ROOT / "buffbot" / "BfBotThm.lua"
MENU_PATH = ROOT / "buffbot" / "BuffBot.menu"
CHANGELOG_PATH = ROOT / "CHANGELOG.md"
FULL_LOCALIZATION_DESIGN_PATH = (
    ROOT / "docs/plans/2026-08-21-full-localization-design.md"
)
FULL_LOCALIZATION_PLAN_PATH = ROOT / "docs/plans/2026-08-21-full-localization.md"
FILE_BACKED_DESIGN_PATH = (
    ROOT / "docs/plans/2026-08-22-file-backed-runtime-localization-design.md"
)
FILE_BACKED_PLAN_PATH = (
    ROOT / "docs/plans/2026-08-22-file-backed-runtime-localization.md"
)

ENTRY_RE = re.compile(r"^@(\d+)\s*=\s*~([^~]*)~\s*$")
EMPTY_ID_RE = re.compile(r"^@\s*=", re.ASCII)
SEMANTIC_COMMENT_RE = re.compile(r"^//\s*([a-z][a-z0-9_.]*)\s*$")
NAMED_PLACEHOLDER_RE = re.compile(r"\{([a-z][a-z0-9_]*)\}")
WEIDU_SENTINEL_RE = re.compile(r"%([A-Za-z_][A-Za-z0-9_]*)%")
WEIDU_PLACEHOLDER_CONTRACT = {108: {"lua_version"}}
EXPECTED_CATALOG_DIRECTORIES = {
    "brazilian_portuguese",
    "english",
    "french",
    "german",
    "italian",
    "polish",
    "russian",
    "schinese",
    "spanish",
}


# Catalog IDs are deliberately grouped so the Lua registry and selected catalog
# can be audited against translator-facing semantic comments.
# Task 2 must derive or validate its runtime registry from this machine-readable
# schema (or these same catalog comments), not introduce an uncontrolled fourth
# hand-maintained copy of the ID/key contract.
CATALOG_SCHEMA = {
    454: "ui.search",
    455: "ui.search.no_matches",
    456: "ui.quick_presets",
    457: "ui.tooltip.hud_shortcuts",
    458: "ui.manual_only",
    460: "ui.speed.normal",
    461: "ui.speed.2x",
    462: "ui.speed.4x",
    463: "ui.speed.tooltip",
    464: "ui.quick_cast.suspended",
    465: "ui.quick_cast.tooltip_suspended",
    466: "ui.header.spell",
    467: "ui.header.duration",
    468: "ui.header.uses",
    469: "ui.header.repeats",
    470: "ui.header.target",
    471: "ui.header.lock",
    552: "reason.item.manual_selection",
    553: "reason.exec.fast_unavailable",
    # Installer strings (100-199)
    100: "installer.component.luajit",
    101: "installer.require.game",
    102: "installer.require.eeex",
    103: "installer.luajit.already_active",
    104: "installer.luajit.missing_ini",
    105: "installer.luajit.missing_dlls",
    106: "installer.luajit.invalid_general",
    107: "installer.luajit.installing",
    108: "installer.luajit.required_version",
    109: "installer.luajit.installed",
    110: "installer.luajit.postcondition_failed",
    111: "installer.component.main",
    113: "installer.catalog_directory",
    727: "ui.view.caster",
    728: "ui.view.recipient",
    729: "ui.view.tooltip_caster",
    730: "ui.view.tooltip_recipient",
    734: "ui.recipient.from_party",
    736: "ui.recipient.no_source",
    741: "ui.party.kind_item",
    742: "ui.party.self_only",
    743: "ui.party.whole_party",
    744: "ui.party.clear",
    745: "ui.party.header.name",
    746: "ui.party.header.uses",
    747: "ui.party.header.duration",
    748: "ui.party.header.recipients",
    749: "feedback.party_clear_partial",
    750: "ui.party.uses_tooltip",
    751: "options.text_size_tiny",
    752: "options.text_size_huge",
    753: "ui.cell.self_only",
    754: "ui.cell.no_source",
    755: "ui.cell.no_uses",
    756: "ui.cell.recipient_dead",
    757: "ui.cell.recipient_ambiguous",
    758: "ui.cell.caster_unavailable",
    759: "ui.cell.variant_unreadable",
    765: "ui.recipient.repeat_count",
    766: "ui.party.filter.all",
    767: "ui.party.filter.planned",
    768: "ui.party.filter.open",
    769: "ui.party.filter.problems",
    770: "ui.party.filter.tooltip",
    771: "feedback.summon_not_conjured",
    772: "ui.party.order.name",
    773: "ui.party.order.cast",
    774: "ui.party.order.tooltip",
    775: "ui.party.clones.off",
    776: "ui.party.clones.image",
    777: "ui.party.clones.simulacrum",
    778: "ui.party.clones.both",
    779: "ui.party.clones.tooltip",
    780: "ui.chip.via_image",
    781: "ui.chip.via_simulacrum",
    782: "ui.repeat.party_split",
    760: "feedback.cell_locked",
    761: "feedback.cell_impossible",
    762: "feedback.cell_covered",
    763: "feedback.cell_no_owner",
    764: "feedback.cell_caster_gone",
    114: "installer.main.luajit_optional",
    # Common and static menu labels (300-399)
    300: "common.buffbot",
    301: "common.party",
    302: "common.summons",
    303: "common.self",
    304: "common.none",
    305: "common.reset",
    306: "common.rename",
    307: "common.new",
    308: "common.add_spell",
    309: "common.remove",
    310: "common.export",
    311: "common.import",
    312: "common.up",
    313: "common.down",
    314: "common.sort",
    315: "common.delete_preset",
    316: "common.delete_preset_compact",
    317: "common.stop",
    318: "common.close",
    319: "common.all_party",
    320: "common.clear",
    321: "common.done",
    322: "common.unlock_targeting",
    323: "common.ok",
    324: "common.cancel",
    325: "common.delete",
    326: "common.select",
    327: "common.enable",
    328: "common.disable",
    329: "common.target",
    330: "common.variant",
    331: "common.spells",
    332: "common.items",
    # Dynamic UI text and complete templates (400-499)
    400: "ui.tooltip.configuration",
    401: "ui.no_allied_summons",
    402: "ui.title.preset",
    403: "ui.title.summons",
    404: "ui.title.summon_preset",
    405: "ui.clone.mislead",
    406: "ui.clone.project_image",
    407: "ui.clone.simulacrum",
    408: "ui.clone.generic",
    409: "ui.cast.all",
    410: "ui.cast.character",
    411: "ui.cast.named",
    412: "ui.cast.summon",
    413: "ui.qualifier.self_only",
    414: "ui.qualifier.party_wide",
    415: "ui.rename_preset_title",
    416: "ui.add_spell_title",
    417: "ui.add_to_buff_list",
    418: "ui.import_config_title",
    419: "ui.select_variant_title",
    420: "ui.delete_preset_confirm",
    421: "ui.variant.selected",
    422: "ui.target.selected",
    423: "ui.repeat.label",
    424: "ui.repeat.spell_tooltip",
    425: "ui.repeat.item_tooltip",
    426: "ui.target.player",
    427: "ui.target.multiple",
    428: "ui.status.casting",
    429: "ui.status.casting_quick_long",
    430: "ui.status.casting_quick_all",
    431: "ui.status.done",
    432: "ui.status.stopped",
    433: "ui.quick_cast.off",
    434: "ui.quick_cast.long",
    435: "ui.quick_cast.all",
    436: "ui.quick_cast.tooltip_unavailable",
    437: "ui.quick_cast.tooltip_off",
    438: "ui.quick_cast.tooltip_long",
    439: "ui.quick_cast.tooltip_all",
    440: "ui.duration.permanent",
    441: "ui.duration.instant",
    442: "ui.duration.hours_minutes",
    443: "ui.duration.hours",
    444: "ui.duration.minutes_seconds",
    445: "ui.duration.minutes",
    446: "ui.duration.seconds",
    447: "ui.category.permanent",
    448: "ui.category.long",
    449: "ui.category.short",
    450: "ui.category.instant",
    451: "ui.category.unknown",
    452: "ui.repeat.compact",
    453: "ui.lock.compact",
    472: "ui.force_recast.off",
    473: "ui.force_recast.low",
    474: "ui.force_recast.all",
    475: "ui.force_recast.tooltip_off",
    476: "ui.force_recast.tooltip_low",
    477: "ui.force_recast.tooltip_all",
    # Player feedback and stable reason text (500-599)
    500: "feedback.no_luajit",
    501: "feedback.combat_stopped",
    502: "feedback.cast_timeout",
    507: "feedback.no_spells_preset",
    508: "feedback.character_remote_control",
    509: "feedback.character_project_image_locked",
    510: "feedback.no_spells_character",
    511: "feedback.no_summon_selected",
    512: "feedback.no_spells_summon",
    513: "feedback.no_spells_summon_with_reason",
    514: "feedback.no_additional_spells",
    515: "feedback.export_success",
    516: "feedback.export_failed",
    517: "feedback.no_exported_configs",
    518: "feedback.import_success",
    519: "feedback.import_failed",
    520: "reason.exec.empty_queue",
    521: "reason.exec.no_valid_entries",
    522: "reason.exec.already_running",
    523: "reason.export.luajit_required",
    524: "reason.export.no_sprite",
    525: "reason.export.no_config",
    526: "reason.export.cannot_open_file",
    527: "reason.import.luajit_required",
    528: "reason.import.no_sprite",
    529: "reason.import.no_filename",
    530: "reason.import.invalid_filename",
    531: "reason.import.cannot_open_file",
    532: "reason.import.empty_file",
    533: "reason.import.parse_error",
    534: "reason.import.exec_error",
    535: "reason.import.invalid_data",
    536: "reason.queue.invalid_summon",
    537: "reason.queue.no_summon_preset",
    538: "reason.queue.caster_resolver_unavailable",
    539: "reason.queue.summon_gone",
    540: "reason.queue.summon_scan_failed",
    541: "reason.queue.no_castable_summon_spells",
    542: "reason.queue.no_preset_index",
    543: "reason.queue.no_castable_preset_spells",
    544: "reason.queue.missing_slot_or_preset",
    545: "reason.queue.no_sprite_in_slot",
    546: "reason.queue.not_locally_controlled",
    547: "reason.queue.no_config_for_slot",
    548: "reason.queue.no_preset_for_slot",
    549: "reason.queue.scan_failed_for_slot",
    550: "reason.queue.project_image_locked",
    551: "reason.queue.no_castable_spells_for_slot",
    # Defaults created for new data only (600-699)
    600: "default.preset.long",
    601: "default.preset.short",
    602: "default.preset.indexed",
    # EEex Options strings (700-722)
    700: "options.tab",
    701: "options.dark_mode",
    702: "options.dark_mode_description",
    703: "options.color_scheme",
    704: "options.color_scheme_description",
    705: "options.color_scheme_bg2",
    706: "options.color_scheme_sod",
    707: "options.color_scheme_bg1",
    783: "options.color_scheme_vbg2",
    784: "options.color_scheme_vsod",
    785: "options.color_scheme_vbg1",
    708: "options.text_size",
    709: "options.text_size_description",
    710: "options.text_size_small",
    711: "options.text_size_medium",
    712: "options.text_size_large",
    713: "options.item_use_mode",
    714: "options.item_use_mode_description",
    715: "options.item_use_inventory",
    716: "options.item_use_swap",
    717: "options.refresh_below",
    718: "options.refresh_below_description",
    719: "options.refresh_below_off",
    720: "options.refresh_below_1m",
    721: "options.refresh_below_5m",
    722: "options.refresh_below_1h",
    723: "ui.order.manual",
    724: "ui.order.duration",
    725: "ui.order.tooltip_manual",
    726: "ui.order.tooltip_duration",
}


def parse_tra(path: Path) -> tuple[dict[int, str], dict[int, str]]:
    """Parse BuffBot's intentionally strict, one-entry-per-line TRA subset."""
    text = path.read_bytes().decode("utf-8", errors="strict")
    entries: dict[int, str] = {}
    semantics: dict[int, str] = {}
    pending_semantic: str | None = None

    for line_number, raw_line in enumerate(text.splitlines(), start=1):
        line = raw_line.strip()
        if not line:
            continue
        semantic_match = SEMANTIC_COMMENT_RE.fullmatch(line)
        if semantic_match:
            if pending_semantic is not None:
                raise ValueError(f"{path}:{line_number}: semantic comment has no entry")
            pending_semantic = semantic_match.group(1)
            continue
        if line.startswith("//"):
            continue
        if EMPTY_ID_RE.match(line):
            raise ValueError(f"{path}:{line_number}: empty TRA id")

        entry_match = ENTRY_RE.fullmatch(line)
        if not entry_match:
            raise ValueError(f"{path}:{line_number}: unsupported TRA syntax")
        tra_id = int(entry_match.group(1))
        value = entry_match.group(2)
        if tra_id in entries:
            raise ValueError(f"{path}:{line_number}: duplicate TRA id @{tra_id}")
        if not value.strip():
            raise ValueError(f"{path}:{line_number}: empty value for @{tra_id}")
        if pending_semantic is None:
            raise ValueError(f"{path}:{line_number}: @{tra_id} lacks a semantic comment")
        if pending_semantic in semantics.values():
            raise ValueError(
                f"{path}:{line_number}: duplicate semantic key {pending_semantic}"
            )
        entries[tra_id] = value
        semantics[tra_id] = pending_semantic
        pending_semantic = None

    if pending_semantic is not None:
        raise ValueError(f"{path}: trailing semantic comment has no entry")
    if not entries:
        raise ValueError(f"{path}: catalog is empty")
    return entries, semantics


def named_placeholders(value: str) -> set[str]:
    return set(NAMED_PLACEHOLDER_RE.findall(value))


def validate_named_placeholders(value: str) -> None:
    remainder = NAMED_PLACEHOLDER_RE.sub("", value)
    if "{" in remainder or "}" in remainder:
        raise ValueError("malformed named placeholder")


def weidu_placeholders(value: str) -> set[str]:
    return set(WEIDU_SENTINEL_RE.findall(value))


def validate_weidu_placeholder_contract(catalog: dict[int, str]) -> None:
    for tra_id, value in catalog.items():
        expected = WEIDU_PLACEHOLDER_CONTRACT.get(tra_id, set())
        actual = weidu_placeholders(value)
        if actual != expected:
            raise ValueError(
                f"WeiDU placeholder mismatch at @{tra_id}: "
                f"expected {sorted(expected)}, got {sorted(actual)}"
            )


def shipped_catalogs() -> list[Path]:
    return sorted(LANG_ROOT.glob("*/setup.tra"))


def runtime_catalog_contract() -> dict[int, tuple[str, str]]:
    english, semantics = parse_tra(LANG_ROOT / "english" / "setup.tra")
    return {
        tra_id: (semantics[tra_id], english[tra_id])
        for tra_id in english
        if not semantics[tra_id].startswith("installer.")
    }


def localization_source() -> str:
    assert LOC_PATH.is_file(), "BfBotLoc.lua is missing"
    return LOC_PATH.read_text(encoding="utf-8")


def localization_runtime(
    catalog_text: str | None = None,
    *,
    open_succeeds: bool = True,
) -> LuaRuntime:
    runtime = LuaRuntime(unpack_returned_tuples=True)
    runtime.globals().test_catalog_text = catalog_text
    runtime.globals().test_open_succeeds = open_succeeds
    runtime.execute(
        """
        BfBot = {}
        test_warnings = {}
        test_open_count = 0
        test_fetch_count = 0
        BfBot._Warn = function(message)
            test_warnings[#test_warnings + 1] = message
        end
        Infinity_FetchString = function(...)
            test_fetch_count = test_fetch_count + 1
            error("runtime localization must not call Infinity_FetchString")
        end

        if test_catalog_text == nil then
            io = nil
        else
            io = {
                open = function(path, mode)
                    test_open_count = test_open_count + 1
                    assert(path == "override/bfbot_l10n.tra")
                    assert(mode == "r")
                    if not test_open_succeeds then return nil end
                    local closed = false
                    return {
                        read = function(self, format)
                            assert(not closed)
                            assert(format == "*a")
                            return test_catalog_text
                        end,
                        close = function(self)
                            assert(not closed)
                            closed = true
                        end,
                    }
                end,
            }
        end
        """
    )
    runtime.execute(localization_source())
    return runtime


def test_parser_rejects_malformed_utf8_duplicate_empty_ids_and_empty_values(
    tmp_path: Path,
):
    bad_utf8 = tmp_path / "bad-utf8.tra"
    bad_utf8.write_bytes(b"// key\n@1 = ~\xff~\n")
    with pytest.raises(UnicodeDecodeError):
        parse_tra(bad_utf8)

    duplicate = tmp_path / "duplicate.tra"
    duplicate.write_text("// one\n@1 = ~One~\n// two\n@1 = ~Two~\n", encoding="utf-8")
    with pytest.raises(ValueError, match="duplicate TRA id @1"):
        parse_tra(duplicate)

    empty_id = tmp_path / "empty-id.tra"
    empty_id.write_text("// key\n@ = ~Missing~\n", encoding="utf-8")
    with pytest.raises(ValueError, match="empty TRA id"):
        parse_tra(empty_id)

    empty_value = tmp_path / "empty-value.tra"
    empty_value.write_text("// key\n@1 = ~~\n", encoding="utf-8")
    with pytest.raises(ValueError, match="empty value"):
        parse_tra(empty_value)

    whitespace_value = tmp_path / "whitespace-value.tra"
    whitespace_value.write_text("// key\n@1 = ~   ~\n", encoding="utf-8")
    with pytest.raises(ValueError, match="empty value"):
        parse_tra(whitespace_value)

    interior_tilde = tmp_path / "interior-tilde.tra"
    interior_tilde.write_text("// key\n@1 = ~first~ second~\n", encoding="utf-8")
    with pytest.raises(ValueError, match="unsupported TRA syntax"):
        parse_tra(interior_tilde)


def test_all_shipped_catalogs_match_english_ids_semantics_and_placeholders():
    english_path = LANG_ROOT / "english" / "setup.tra"
    english, english_semantics = parse_tra(english_path)
    assert english_semantics == CATALOG_SCHEMA

    catalogs = shipped_catalogs()
    shipped_languages = {path.parent.name for path in catalogs}
    assert shipped_languages == EXPECTED_CATALOG_DIRECTORIES, (
        "shipped catalog mismatch: "
        f"missing={sorted(EXPECTED_CATALOG_DIRECTORIES - shipped_languages)}, "
        f"unexpected={sorted(shipped_languages - EXPECTED_CATALOG_DIRECTORIES)}"
    )
    for catalog_path in catalogs:
        catalog, semantics = parse_tra(catalog_path)
        assert catalog.keys() == english.keys()
        assert semantics == english_semantics
        for tra_id in english:
            assert named_placeholders(catalog[tra_id]) == named_placeholders(
                english[tra_id]
            ), f"named placeholder mismatch in {catalog_path} @{tra_id}"
            assert weidu_placeholders(catalog[tra_id]) == weidu_placeholders(
                english[tra_id]
            ), f"WeiDU placeholder mismatch in {catalog_path} @{tra_id}"


def test_text_size_description_says_what_the_setting_cannot_do():
    """Measured in a lab: the parchment face the list and its headers use
    shrinks but does not grow, so Large and Huge move only the title and the
    button captions (#112). A player choosing a size has to be told, or they
    pick Huge and wonder why the table did not change."""
    english, _ = parse_tra(ROOT / "buffbot/lang/english/setup.tra")
    italian, _ = parse_tra(ROOT / "buffbot/lang/italian/setup.tra")
    chinese, _ = parse_tra(ROOT / "buffbot/lang/schinese/setup.tra")

    assert "all panel text" not in english[709].lower()
    assert "smaller than the game's own size but not larger" in english[709].lower()
    assert "close and reopen" not in english[709].lower()

    assert "più piccoli del testo del gioco, ma non più grandi" in italian[709].lower()
    assert "classici pulsanti in pietra" not in italian[709].lower()

    # Seven translations still carry the previous wording until a translator
    # updates them; what is pinned here is that this one has not silently
    # drifted into claiming something else in the meantime.
    assert "石质按钮上的文字" in chinese[709]
    assert "关闭并重新打开" not in chinese[709]


def test_catalog_directory_metadata_is_safe_and_matches_its_language_folder():
    for catalog_path in shipped_catalogs():
        catalog, semantics = parse_tra(catalog_path)
        directory = catalog[113]

        assert semantics[113] == "installer.catalog_directory"
        assert directory == catalog_path.parent.name
        assert re.fullmatch(r"[a-z][a-z0-9_]*", directory, re.ASCII)


def test_reviewed_english_and_chinese_ui_wording_is_exact():
    english, _ = parse_tra(LANG_ROOT / "english" / "setup.tra")
    chinese, _ = parse_tra(LANG_ROOT / "schinese" / "setup.tra")

    assert english[308] == "Add Spell/Item"
    assert english[416] == "Add Spell or Item to Buff List"
    assert english[452] == "R{count}"
    assert english[453] == "[L]"
    assert english[500] == (
        "BuffBot: LuaJIT not detected. Quick Cast, Export/Import, and logging"
        " are disabled. Install EEex LuaJIT component for full functionality."
    )
    for tra_id in (507, 510, 514, 543, 551):
        assert "spell" in english[tra_id].lower()
        assert "item" in english[tra_id].lower()

    assert chinese[308] == "添加法术/物品"
    assert chinese[409] == "全部执行"
    assert chinese[410] == "执行：当前角色"
    assert chinese[411] == "执行：{name}"
    assert chinese[412] == "执行：当前召唤物"
    assert chinese[428] == "执行中……"
    assert chinese[429] == "执行中（快速施法：仅长效）……"
    assert chinese[430] == "执行中（快速施法：全部）……"
    assert chinese[442] == "{hours}时{minutes}分"
    assert chinese[443] == "{hours}时"
    assert chinese[444] == "{minutes}分{seconds}秒"
    assert chinese[445] == "{minutes}分"
    assert chinese[446] == "{seconds}秒"
    assert chinese[452] == "{count}次"
    assert chinese[453] == "[锁]"
    assert chinese[500] == (
        "BuffBot：未检测到 LuaJIT。快速施法、导入/导出和日志记录已禁用。"
        "请安装 EEex LuaJIT 组件以启用完整功能。"
    )
    for tra_id in (509, 550):
        assert "本体受投影术限制" in chinese[tra_id]
    for tra_id in (507, 510, 514, 543, 551):
        assert "法术" in chinese[tra_id]
        assert "物品" in chinese[tra_id]


def test_italian_catalog_has_no_untranslated_english_prose_and_keeps_gab_terms():
    english, _ = parse_tra(LANG_ROOT / "english" / "setup.tra")
    italian, _ = parse_tra(LANG_ROOT / "italian" / "setup.tra")

    invariant_ids = {300, 323, 402, 404, 427, 452, 602, 700, 705, 706, 707}
    same_as_english = {
        tra_id for tra_id in english if italian[tra_id] == english[tra_id]
    }
    assert same_as_english == invariant_ids

    assert italian[303] == "Su di sé"
    assert italian[413] == "(Solo su di sé)"
    assert italian[742] == "Solo su di sé"
    assert "Ingannare" in italian[405]
    assert "Ologramma" in italian[406]
    assert "Simulacro" in italian[407]
    assert "Pelle di Pietra" in italian[718]
    assert f'"{italian[716]}"' in italian[714]
    assert f'"{italian[717]}"' in italian[475]
    assert f'"{italian[474]}"' in italian[718]
    assert f'"{italian[727]}"' in italian[760]
    assert f'"{italian[743]}"' in italian[762]


def test_no_shipped_catalog_offers_the_retired_f12_presets():
    # BuffBot no longer grants F12 preset innates: their names (@200-@207) and
    # their feedback (@503-@506) are gone from every catalog.
    retired = {*range(200, 208), *range(503, 507)}
    for catalog_path in shipped_catalogs():
        catalog, _ = parse_tra(catalog_path)
        assert retired.isdisjoint(catalog), catalog_path.parent.name
        assert not any("F12" in value for value in catalog.values()), (
            catalog_path.parent.name
        )


@pytest.mark.parametrize(
    "bad_value",
    (
        "Required LuaVersionExternal",
        "Required LuaVersionExternal: %runtime_version%",
    ),
    ids=("omitted", "renamed"),
)
def test_weidu_placeholder_contract_rejects_omitted_or_renamed_required_token(
    bad_value: str,
):
    with pytest.raises(ValueError, match=r"WeiDU placeholder mismatch at @108"):
        validate_weidu_placeholder_contract({108: bad_value})


def test_catalog_values_contain_no_legacy_or_unresolved_sentinels():
    for catalog_path in shipped_catalogs():
        catalog, _ = parse_tra(catalog_path)
        validate_weidu_placeholder_contract(catalog)
        for tra_id, value in catalog.items():
            assert "BFBOTUITRA_" not in value, f"legacy marker in {catalog_path} @{tra_id}"
            assert not re.search(r"@\d+", value), f"raw TRA ref in {catalog_path} @{tra_id}"


@pytest.mark.parametrize(
    "value",
    [
        "Unmatched opening brace {name",
        "Unmatched closing brace name}",
        "Doubled braces {{name}}",
    ],
)
def test_named_placeholder_validation_rejects_unmatched_and_doubled_braces(
    value: str,
):
    with pytest.raises(ValueError, match="malformed named placeholder"):
        validate_named_placeholders(value)


def test_catalog_named_placeholders_are_well_formed():
    for catalog_path in shipped_catalogs():
        catalog, _ = parse_tra(catalog_path)
        for tra_id, value in catalog.items():
            try:
                validate_named_placeholders(value)
            except ValueError as error:
                raise AssertionError(
                    f"malformed named placeholder in {catalog_path} @{tra_id}"
                ) from error


def test_runtime_registry_exactly_matches_runtime_only_catalog_contract():
    runtime = localization_runtime()
    registry = runtime.globals().BfBot.L10N._Registry

    actual: dict[int, tuple[str, str]] = {}
    for key, entry in registry.items():
        tra_id = entry["id"]
        assert tra_id not in actual, f"duplicate runtime catalog id {tra_id}"
        actual[tra_id] = (key, entry["fallback"])

    assert actual == runtime_catalog_contract()


def test_retired_catalog_rows_are_not_registered_or_runtime_addressable():
    # A catalog an earlier version installed still carries the F12 innate
    # names; a development deploy keeps that catalog in place.
    runtime = localization_runtime(
        "@200 = ~poisoned runtime innate name~\n@305 = ~Selected Reset~\n"
    )

    assert runtime.eval('BfBot.L10N._Registry["innate.preset_1"]') is None
    unknown = runtime.eval('BfBot.L10N.Get("innate.preset_1")')
    assert "innate.preset_1" in unknown
    assert "missing" in unknown.lower()
    assert "poisoned runtime innate name" not in unknown
    assert runtime.eval('BfBot.L10N.Get("common.reset")') == "Selected Reset"
    assert runtime.globals().test_open_count == 1
    assert runtime.globals().test_fetch_count == 0


def test_selected_utf8_catalog_is_loaded_and_cached_without_native_tlk_access():
    runtime = localization_runtime(
        "@305 = ~重置~\n@404 = ~{preset}：{summon}~\n"
    )

    assert runtime.eval('BfBot.L10N.Get("common.reset")') == "重置"
    assert runtime.eval('BfBot.L10N.Get("common.reset")') == "重置"
    assert runtime.eval('BfBot.L10N.Get("ui.title.summon_preset")') == (
        "{preset}：{summon}"
    )
    assert runtime.globals().test_open_count == 1
    assert runtime.globals().test_fetch_count == 0


@pytest.mark.parametrize("catalog_path", shipped_catalogs())
def test_runtime_serves_every_registered_value_from_each_shipped_catalog(
    catalog_path: Path,
):
    catalog, _ = parse_tra(catalog_path)
    runtime = localization_runtime(catalog_path.read_text(encoding="utf-8"))
    registry = runtime.globals().BfBot.L10N._Registry

    seen = 0
    for key, entry in registry.items():
        assert runtime.globals().BfBot.L10N.Get(key) == catalog[entry["id"]]
        seen += 1

    assert seen == len(runtime_catalog_contract())
    assert runtime.globals().test_open_count == 1
    assert runtime.globals().test_fetch_count == 0


def test_catalog_parser_ignores_unknown_empty_malformed_and_interior_tilde_rows():
    runtime = localization_runtime(
        "\n".join(
            (
                "// comment",
                "@305 = ~重置~",
                "@305 = ~second value must lose~",
                "@9999 = ~ignored~",
                "@306 = ~   ~",
                "@307 = ~contains ~ tilde~",
                "@308 = ~valid value~ trailing",
                "@309 = valid value without delimiters",
                "@310 = ~~",
                "not a TRA row",
            )
        )
    )

    assert runtime.eval('BfBot.L10N.Get("common.reset")') == "重置"
    assert runtime.eval('BfBot.L10N.Get("common.rename")') == "Rename"
    assert runtime.eval('BfBot.L10N.Get("common.new")') == "New"
    assert runtime.eval('BfBot.L10N.Get("common.add_spell")') == "Add Spell/Item"
    assert runtime.eval('BfBot.L10N.Get("common.remove")') == "Remove"
    assert runtime.eval('BfBot.L10N.Get("common.export")') == "Export"
    assert runtime.globals().test_open_count == 1
    assert runtime.globals().test_fetch_count == 0


@pytest.mark.parametrize(
    ("catalog_text", "open_succeeds"),
    ((None, True), ("", False), ("", True)),
    ids=("io-missing", "open-failed", "empty-catalog"),
)
def test_missing_io_or_catalog_uses_complete_english_fallback(
    catalog_text: str | None,
    open_succeeds: bool,
):
    runtime = localization_runtime(catalog_text, open_succeeds=open_succeeds)
    registry = runtime.globals().BfBot.L10N._Registry

    for key, entry in registry.items():
        assert runtime.globals().BfBot.L10N.Get(key) == entry["fallback"]

    assert runtime.globals().test_open_count == (0 if catalog_text is None else 1)
    assert runtime.globals().test_fetch_count == 0


def test_format_reorders_named_placeholders_and_preserves_literal_percent_values():
    runtime = localization_runtime(
        "@404 = ~{preset}：{summon}~\n"
    )

    formatted = runtime.globals().BfBot.L10N.Format(
        "ui.title.summon_preset",
        runtime.table_from({"summon": "分身 100%", "preset": "%Boss%"}),
    )
    assert formatted == "%Boss%：分身 100%"


def test_format_keeps_missing_template_values_visible():
    runtime = localization_runtime()

    formatted = runtime.globals().BfBot.L10N.Format(
        "ui.title.summon_preset",
        runtime.table_from({"summon": "Clone"}),
    )
    assert formatted == "BuffBot - Clone - {preset}"


def test_unknown_key_returns_marker_and_warns_only_once_when_available():
    runtime = localization_runtime()
    get = runtime.globals().BfBot.L10N.Get

    marker = get("unknown.player_text")
    assert "unknown.player_text" in marker
    assert "missing" in marker.lower()
    assert get("unknown.player_text") == marker
    assert runtime.eval("#test_warnings") == 1

    runtime.execute("BfBot._Warn = nil")
    assert "another.unknown" in get("another.unknown")


def test_reason_formatter_localizes_registered_codes_and_preserves_legacy_prose():
    runtime = localization_runtime()
    reason = runtime.globals().BfBot.L10N.Reason

    assert reason(
        "reason.queue.no_preset_for_slot",
        runtime.table_from({"preset": 3, "slot": 1}),
    ) == "no preset 3 for slot 1"
    assert reason(
        "reason.import.cannot_open_file",
        runtime.table_from({"error": "denied 100%"}),
    ) == "cannot open file: denied 100%"
    assert reason("legacy hot-reload prose", runtime.table()) == (
        "legacy hot-reload prose"
    )
    assert reason(None, runtime.table()) is None

    missing_detail = reason(
        "reason.queue.no_preset_for_slot", runtime.table_from({"slot": 1})
    )
    assert "{preset}" not in missing_detail
    assert "reason.queue.no_preset_for_slot" in missing_detail

    unknown = reason("reason.future.unknown", runtime.table())
    assert "reason.future.unknown" in unknown
    assert "missing" in unknown.lower()


def test_reason_registry_recognizer_and_producers_have_exact_parity():
    runtime = localization_runtime()
    registry = runtime.globals().BfBot.L10N._Registry
    registered = {
        key for key in registry.keys() if key.startswith("reason.")
    }

    localization_source = LOC_PATH.read_text(encoding="utf-8")
    reason_map = re.search(
        r"local _reasonKeys = \{(?P<body>.*?)\n\}",
        localization_source,
        re.DOTALL,
    )
    assert reason_map is not None
    recognized_pairs = re.findall(
        r'\["(reason\.[a-z0-9_.]+)"\]\s*=\s*'
        r'"(reason\.[a-z0-9_.]+)"',
        reason_map.group("body"),
    )
    recognized = {code for code, _ in recognized_pairs}
    assert len(recognized_pairs) == len(recognized)
    assert all(code == key for code, key in recognized_pairs)

    producer_pattern = re.compile(
        r'\breturn\s+(?:nil|false)\s*,\s*'
        r'["\'](reason\.[a-z0-9_.]+)["\']'
    )
    produced = set()
    for path in (
        PERSIST_PATH,
        EXEC_PATH,
        ROOT / "buffbot/BfBotFst.lua",
        ROOT / "buffbot/BfBotApz.lua",
        # The plan model is in this list so the guard covers it, not because
        # it produces codes: its rejections are the plain identifiers in
        # BfBot.Plan.REASON, which a view maps to text. Should a reason.* code
        # ever be returned from there, it has to be registered like any other.
        ROOT / "buffbot/BfBotPln.lua",
    ):
        produced.update(
            producer_pattern.findall(path.read_text(encoding="utf-8"))
        )

    # Item preflight logs its reason directly instead of returning a tuple.
    assert 'Get("reason.item.manual_selection")' in EXEC_PATH.read_text(encoding="utf-8")
    produced.add("reason.item.manual_selection")
    assert registered == recognized == produced


def test_catalog_values_are_returned_literally_and_never_executed_as_lua():
    runtime = localization_runtime(
        '@305 = ~"; test_catalog_code_executed = 1; --~\n'
    )

    assert runtime.eval('BfBot.L10N.Get("common.reset")') == (
        '"; test_catalog_code_executed = 1; --'
    )
    assert runtime.globals().test_catalog_code_executed is None
    assert runtime.globals().test_fetch_count == 0


def test_runtime_module_compiles_under_luajit21():
    runtime = LuaRuntime(unpack_returned_tuples=True)
    compile_chunk = runtime.eval(
        "function(source) local chunk, err = loadstring(source); return chunk, err end"
    )

    chunk, error = compile_chunk(localization_source())
    assert chunk is not None, error


def test_persistence_public_failures_use_catalog_reason_codes():
    source = PERSIST_PATH.read_text(encoding="utf-8")
    returned_failure_codes = set(
        re.findall(r'return\s+(?:false|nil),\s*"([^"]+)"', source)
    )
    expected_failure_codes = {
        CATALOG_SCHEMA[tra_id] for tra_id in range(523, 552)
    }

    assert returned_failure_codes == expected_failure_codes


def test_bootstrap_loads_core_then_localization_before_all_consumers():
    source = MAIN_PATH.read_text(encoding="utf-8")

    assert "file-backed localization with English fallback" in source
    core_pos = source.index('Infinity_DoFile("BfBotCor")')
    loc_pos = source.index('Infinity_DoFile("BfBotLoc")')
    no_luajit_pos = source.index("if BfBot._noIO then")
    theme_pos = source.index('Infinity_DoFile("BfBotThm")')
    assert core_pos < loc_pos < no_luajit_pos < theme_pos


def test_localization_source_has_no_native_fetch_or_activation_boundary():
    loc = LOC_PATH.read_text(encoding="utf-8")
    ui = UI_PATH.read_text(encoding="utf-8")

    assert "Infinity_FetchString" not in loc
    assert "L10N.Activate" not in loc
    assert "L10N.Activate" not in ui
    assert "_l10nTlkReady" not in loc
    assert "_l10nTlkReady" not in ui
    assert "BfBot.L10N.StrRef" not in loc


def test_deploy_verifies_and_copies_runtime_localization_module():
    source = DEPLOY_PATH.read_text(encoding="utf-8")
    file_loops = re.findall(r"for f in ([^;]+); do", source)

    assert source.startswith("#!/bin/bash\nset -e\n")
    assert len(file_loops) >= 2
    assert "BfBotLoc.lua" in file_loops[0].split()
    assert "BfBotLoc.lua" in file_loops[1].split()
    assert "bfbot_l10n.tra" in source
    assert "preserving existing WeiDU-selected runtime catalog" in source
    assert "English fallback" in source
    assert "setup.tra" not in source
    assert "exists but is not a regular file" in source
    # BuffBot writes no TLK, so neither does the development deploy.
    assert "patch_tlk" not in source
    assert "dialog.tlk" not in source
    assert "bfbot_strrefs" not in source


def test_installer_localization_contract_copies_selected_catalog_and_writes_no_tlk_string():
    source = TP2_PATH.read_text(encoding="utf-8")
    language_pos = source.index("LANGUAGE")
    helper_label_pos = source.index("LABEL ~BuffBot-LuaJIT~")

    assert source.index("ALWAYS") < language_pos < helper_label_pos
    assert source[:language_pos].rstrip().endswith("END")
    for directory in EXPECTED_CATALOG_DIRECTORIES:
        assert f"~buffbot/lang/{directory}/setup.tra~" in source
    assert "BEGIN @100" in source
    assert "BEGIN @111" in source
    expected_installer_ref_counts = {
        100: 1,
        101: 2,
        102: 2,
        **{catalog_id: 1 for catalog_id in range(103, 112)},
        114: 1,
    }
    english, _ = parse_tra(LANG_ROOT / "english" / "setup.tra")
    for catalog_id in list(range(100, 112)) + [114]:
        assert (
            source.count(f"@{catalog_id}")
            == expected_installer_ref_counts[catalog_id]
        )
        assert english[catalog_id] not in source

    assert source.count("@113") == 1
    assert "OUTER_SPRINT bfbot_selected_language @113" in source
    assert "RESOLVE_STR_REF" not in source
    assert "bfbot_strrefs" not in source
    assert "BFBOTIB" not in source
    selected_copy = re.search(
        r"COPY\s+~buffbot/lang/%bfbot_selected_language%/setup\.tra~\s+"
        r"~override/bfbot_l10n\.tra~",
        source,
    )
    assert selected_copy is not None
    following_copy = source.index("COPY ~buffbot/BfBotCls.lua~", selected_copy.end())
    assert "EVALUATE_BUFFER" not in source[selected_copy.start():following_copy]
    assert "bfbot_l10n.generated" not in source
    assert "bfbot_l10n.txt" not in source
    assert "bfbot_l10n_" not in source
    assert "COPY ~buffbot/BfBotLoc.lua~" in source


def test_localization_documentation_describes_the_selected_directory_marker():
    design = FILE_BACKED_DESIGN_PATH.read_text(encoding="utf-8")
    plan = FILE_BACKED_PLAN_PATH.read_text(encoding="utf-8")

    for source in (design, plan):
        assert "@113" in source
        assert "OUTER_SPRINT" in source
        assert "%bfbot_selected_language%" in source
        assert "non-translatable" in source.casefold()
        assert "WeiDU 249" in source
        assert "%LANGUAGE%" in source
        assert "same-process" in source.casefold()


def test_file_backed_plan_documentation_names_real_tests_and_truthful_atomic_stage_set():
    source = FILE_BACKED_PLAN_PATH.read_text(encoding="utf-8")
    task_1 = source.split("### Task 1:", 1)[1].split("### Task 2:", 1)[0]
    task_2 = source.split("### Task 2:", 1)[1].split("### Task 3:", 1)[0]

    assert "tests/test_repeat_ui.py" in task_1
    assert "tests/test_ui_selection.py" in task_1
    assert "tests/test_repeat_counts.py" not in task_1
    assert "tests/test_selection_refresh.py" not in task_1

    assert "buffbot/M_BfBot.lua" in task_2
    assert "buffbot/lang/english/setup.tra" in task_2
    assert "buffbot/lang/schinese/setup.tra" in task_2
    assert "buffbot/BfBotUI.lua" not in task_2


def test_historical_localization_documentation_uses_banners_not_rewrites():
    design = FULL_LOCALIZATION_DESIGN_PATH.read_text(encoding="utf-8")
    plan = FULL_LOCALIZATION_PLAN_PATH.read_text(encoding="utf-8")

    for source in (design, plan):
        opening = "\n".join(source.splitlines()[:8])
        assert "**SUPERSEDED**" in opening
        assert "2026-08-22-file-backed-runtime-localization-design.md" in opening
        assert "historical" in opening.casefold()

    old_architecture = "TLK-backed " + "runtime localization"
    assert f"### {old_architecture} (selected)" in design
    assert f"### Task 2: Build the {old_architecture} API" in plan


def test_current_facing_localization_sections_state_file_and_tlk_ownership():
    readme = (ROOT / "README.md").read_text(encoding="utf-8")
    localization_doc = (ROOT / "docs/localization.md").read_text(encoding="utf-8")
    readme_lang = readme.split("### Languages & Localization", 1)[1].split(
        "### Console Tests", 1
    )[0]
    assert "`override/bfbot_l10n.tra`" in readme_lang
    assert "writes nothing to `dialog.tlk`" in readme_lang
    assert "docs/localization.md" in readme_lang
    assert "`override/bfbot_l10n.tra`" in localization_doc
    assert (
        "It fetches none of its own strings from the game TLK and adds none to it."
        in localization_doc
    )
    assert "Earlier versions wrote the eight F12 preset innate names" in localization_doc

    changelog = CHANGELOG_PATH.read_text(encoding="utf-8")
    localization_release = changelog.split("\n## v1.8.0-alpha", 1)[1].split(
        "\n## ", 1
    )[0]
    assert "Runtime UI localization is file-backed" in localization_release
    assert "`override/bfbot_l10n.tra`" in localization_release
    assert "Only the eight generated F12 SPL names remain TLK-backed" in localization_release

    design = FILE_BACKED_DESIGN_PATH.read_text(encoding="utf-8")
    decision = design.split("## Decision", 1)[1].split("## Considered Approaches", 1)[0]
    normalized_decision = " ".join(decision.split())
    assert "will not use `Infinity_FetchString` for UI" in normalized_decision
    assert "selected UTF-8 `.tra` catalog" in normalized_decision
    assert "eight generated F12 innate spell names" in normalized_decision

    plan = FILE_BACKED_PLAN_PATH.read_text(encoding="utf-8")
    summary = plan.split("---", 1)[0]
    assert "selected UTF-8 runtime catalog" in summary
    assert "retaining TLK ownership only for generated innate SPL names" in summary

    # The TLK-backed innate names left with the F12 preset innates; both
    # documents say so up front instead of being rewritten.
    for source in (design, plan):
        opening = "\n".join(source.splitlines()[:8])
        assert "BuffBot no longer generates F12 preset innates" in opening
        assert "now writes nothing to the TLK" in opening


def test_release_changelog_records_final_automated_and_live_boundaries():
    source = CHANGELOG_PATH.read_text(encoding="utf-8")
    releases = source.split("\n## ")[1:]
    if releases[0].startswith("Unreleased"):
        releases = releases[1:]
    current_release = releases[0]
    current_normalized = current_release.casefold()
    # Wrapped at 78 columns, so a phrase worth pinning often spans two
    # lines; `flat` is the same text with its line breaks collapsed.
    flat = " ".join(current_normalized.split())

    assert current_release.startswith("[1.19.0]")
    assert "#123" in flat and "#124" in flat
    assert "write magic" in flat and "learn spell" in flat
    assert "2,308 offline tests" in flat
    assert "bg2:ee 2.7.3.0 lab with eeex 1.3.1" in flat
    assert "all 31 phases passed and none failed" in flat
    assert "46 player-state fields" in flat
    assert "unlinked ea 4 ally remained excluded" in flat
    assert "third-party companion mods were not tested live" in flat

    memorized_release = next(r for r in releases if r.startswith("v1.18.1 "))
    memorized_flat = " ".join(memorized_release.casefold().split())
    assert memorized_release.startswith(
        "v1.18.1 (2026-12-29) — Discover memorized-only innates and spells"
    )
    assert "m_memorizedspells" in memorized_flat
    assert "p_sp1d" in memorized_flat
    assert "p_sp2d" in memorized_flat
    assert "automated: 2,227 offline tests" in memorized_flat
    assert "bg2:ee 2.7.3.0 lab with eeex 1.3.1" in memorized_flat
    assert "all 31 phases passed and none failed" in memorized_flat
    assert "exhausted (`count = 0`) retention" in memorized_flat
    assert "full dusk npc mod install were not run live" in memorized_flat

    apz_release = " ".join(
        source.split("\n## v1.18.0 (2026-12-15)", 1)[1]
        .split("\n## ", 1)[0].casefold().split())
    assert apz_release.startswith(
        "— auto-pause: spell cast suppression during buff runs"
    )
    assert "bfbotapz.lua" in apz_release
    assert "all 31 phases with 0 failures" in apz_release

    mp_lock_release = " ".join(
        source.split("\n## v1.17.1 (2026-12-11)", 1)[1]
        .split("\n## ", 1)[0].casefold().split())
    assert mp_lock_release.startswith(
        "— multiplayer unassigned-caster read-only lock"
    )
    assert "bbremotelock" in mp_lock_release
    assert "importlegacy" in mp_lock_release
    assert "automated: 2,193 offline tests" in mp_lock_release
    assert "bg2:ee 2.7.3.0 lab with eeex 1.3.1" in mp_lock_release
    assert "all 30 phases passed and none failed" in mp_lock_release
    assert (
        "two live networked game instances over tcp/directplay were not run"
        in mp_lock_release
    )

    themes_release = " ".join(
        source.split("\n## v1.17.0 (2026-12-10)", 1)[1]
        .split("\n## ", 1)[0].casefold().split())
    assert themes_release.startswith(
        "— classic enhanced edition ui themes, "
        "game-matched hud button & unstretched 3-slice search bar"
    )
    assert "bfbotfv2" in themes_release
    assert "bfbotab" in themes_release
    assert "3-slice" in themes_release
    assert "automated: 2,188 offline tests" in themes_release
    assert "bg2:ee 2.7.3.0 lab with eeex 1.3.1" in themes_release
    assert "all 30 phases passed and none failed" in themes_release
    assert "verified offline rather than in separate engine labs" in themes_release

    fps_release = " ".join(
        source.split("\n## v1.16.4 (2026-12-09)", 1)[1]
        .split("\n## ", 1)[0].casefold().split())
    assert fps_release.startswith(
        "— gate per-frame list render hook & persist eeex options strings"
    )
    assert "beforelistrenderingitem_enabled" in fps_release
    assert "buffbot_main" in fps_release
    assert "automated: 2,139 offline tests" in fps_release
    assert "bg2:ee 2.7.3.0 lab with eeex 1.3.1" in fps_release
    assert "alternate engine builds and full multiplayer tcp gameplay were not run" in fps_release

    mp_guest_release = " ".join(
        source.split("\n## v1.16.3 (2026-12-09)", 1)[1]
        .split("\n## ", 1)[0].casefold().split())
    assert mp_guest_release.startswith(
        "— multiplayer guests keep their presets across save loads"
    )
    assert "buffbot_mp_guest.lua" in mp_guest_release
    assert "protagonist" in mp_guest_release
    assert "automated: 2,137 offline tests" in mp_guest_release
    assert "917 checks passed and none failed" in mp_guest_release
    assert (
        "two live networked game instances over tcp/directplay were not run"
        in mp_guest_release
    )

    italian_release = " ".join(
        source.split("\n## v1.16.2 (2026-11-16)", 1)[1]
        .split("\n## ", 1)[0].casefold().split())
    assert italian_release.startswith("— complete italian translation")
    assert "72 updated entries across the 252-entry catalog" in italian_release
    assert "no runtime lua, menu, installer or save schema changes" in italian_release
    assert "automated: 2,124 offline tests" in italian_release
    assert "909 checks passed and none failed" in italian_release
    assert (
        "visual caption fit across alternate resolutions and engines was not "
        "checked in game"
    ) in italian_release

    overwrite_release = " ".join(
        source.split("\n## v1.16.1 (2026-11-08)", 1)[1]
        .split("\n## ", 1)[0].casefold().split())
    assert overwrite_release.startswith(
        "— what the game files hold no longer hides a spell")
    # The rule the release applies, and the one cap it keeps on purpose.
    assert "game data never stops, warns or hides anything" in overwrite_release
    assert "the table's cast candidates still win" in overwrite_release
    assert "it refuses nothing, it only bounds the wait" in overwrite_release
    # Its automated and live boundaries.
    assert "automated: 2,123 offline tests" in overwrite_release
    assert "909 checks passed and none failed" in overwrite_release
    assert "a hand-edited 5e wrapper was not tried in a live game" in overwrite_release

    summon_release = " ".join(
        source.split("\n## v1.16.0 (2026-11-04)", 1)[1]
        .split("\n## ", 1)[0].casefold().split())
    assert summon_release.startswith(
        "— a summon can be buffed, and the table is finished")
    # Why the prefix on a summon target cannot be dropped as noise.
    assert "a bare script name" in summon_release
    # The one measured rule the whole feature rests on, and its cost.
    assert "uninterruptible and does not wait for the aura" in summon_release
    assert "the ordinary spell action never completes" in summon_release
    # The store is written at cast time, and why.
    assert "an action resolves its target when it runs" in summon_release
    # The cap that went, rather than being raised.
    assert "the party cap written into geometry" in summon_release
    # What a row's repeat means when its owners disagree.
    assert "repeat its owners ask for" in summon_release
    # Churn is not a fault.
    assert "ordinary churn" in summon_release
    # And the refusals that were chosen over guessing.
    assert "a stated gap beats a hopeful one" in summon_release

    order_release = " ".join(
        source.split("\n## v1.15.0 (2026-11-04)", 1)[1]
        .split("\n## ", 1)[0].casefold().split())
    # What a row's place in the cast order means, which is the whole reason
    # the second reading exists: a row has several owners.
    assert "earliest priority any of its owners gives it" in order_release
    # The switch is a view over the creation rows, not a second state. A
    # later reimplementation that stores its own would drift from the rows.
    assert ("shortcut over the rows, not a second place the state lives"
            in order_release)
    # The cut the plan and the seeding both make, and the direction of it.
    assert "only the ones after the creation" in order_release
    assert ("an image conjuring an image is not what anybody meant"
            in order_release)
    # The seeding is a default, so no row may be withheld.
    assert "this is a default and not a filter" in order_release
    # The distinction the missing-2DA fix restored.
    assert '"no rules" and "no slots" must not look alike' in order_release
    # And that the engine-facing defect was not found offline.
    assert "not by a test" in order_release

    prediction_release = " ".join(
        source.split("\n## v1.14.0 (2026-11-03)", 1)[1]
        .split("\n## ", 1)[0].casefold().split())
    # What the release is for, and the one property that makes it work: the
    # predicted tab IS the clone's own preset, not a copy to reconcile.
    assert "configured before it is conjured" in prediction_release
    assert "carries the identity the real spawn will have" in prediction_release
    # The engine rules a tidier reimplementation would get wrong, each with
    # the reason it cannot be simplified.
    assert "reads the first level field rather than a mean" in prediction_release
    assert "would invent slots" in prediction_release
    assert (
        "survive on the copy but do not refill its book" in prediction_release)
    # Unreadable rules refuse rather than answering "no spells".
    assert (
        '"no slots" and "no rules" must not look alike' in prediction_release)
    # One budget where the engine has one.
    assert "share one budget where the engine does" in prediction_release
    # The defect, and that it was not a test that found it.
    assert "silently did nothing" in prediction_release
    # And why the plan shrank: the cast path never used the plan model's queue.
    assert "no caller outside the tests" in prediction_release

    table_release = " ".join(
        source.split("\n## v1.13.0 (2026-11-03)", 1)[1]
        .split("\n## ", 1)[0].casefold().split())
    # What that release is for: the table became editable.
    assert "every recipient has a checkbox" in table_release
    assert "ticking one is how a buff is added" in table_release
    # The two states that are ours, with the reason each exists, so neither
    # is dropped later as "the reference UI manages with four".
    assert "repeats are ours" in table_release
    assert "silently refuses a click is worse" in table_release
    # The rule that keeps the table honest about what it offers.
    assert "never offers a tick the plan would then refuse" in table_release
    # What the Party cell means, which is where both lab defects lived.
    assert "means everybody, not one area cast" in table_release
    # And the measurement behind the text-size disclosure.
    assert "shrinks but does not grow" in table_release
    corners_release = " ".join(
        source.split("\n## v1.12.9 (2026-11-02)", 1)[1]
        .split("\n## ", 1)[0].casefold().split())
    # Why the corners were open, stated so the rail cannot go back to being
    # laid only between the corner cells.
    assert "covers 27x25 of its cell" in corners_release
    assert "the rails now run the whole edge" in corners_release
    # The scale grew without renumbering, which is what keeps an upgrade from
    # resizing somebody's panel.
    assert "keep the numbers they are stored under" in corners_release
    # Delete Preset moved but kept the footer's rule.
    assert "greys out rather than leaving a hole" in corners_release
    # The portrait finding, so the day is not spent again.
    assert "measured, and not possible" in corners_release
    party_release = " ".join(source.split("\n## v1.12.8 (2026-11-02)", 1)[1]
                             .split("\n## ", 1)[0].casefold().split())
    # The reading the release is named for, and the two things it is careful
    # about. A later change that quietly fans a party-wide cast into one chip
    # per character, or hides a recipient nobody can supply, loses both.
    assert "one row per buff" in party_release
    assert "single chip saying **party**" in party_release
    assert "amber and says why" in party_release
    # Why the use count is a plain number. The fraction is not to come back
    # on the grounds that it was more informative -- it was, and it misread.
    assert "a column headed uses is read as how many you have" in party_release
    # The palette rule the parchment theme broke, stated so it cannot be
    # "fixed" again by lightening the quiet tone.
    assert "quiet tone was *lighter* than its body text" in party_release
    # What was tried and does not work, so nobody spends the day again.
    assert "the engine's portrait control cannot live in a list" in party_release
    assert "ignores the list's clip rectangle" in party_release
    # The defect that 1780 green offline tests could not see, and why.
    assert "nothing offline can reach" in party_release
    press_release = source.split("\n## v1.12.7 (2026-11-01)", 1)[1].split(
        "\n## ", 1
    )[0].casefold()
    # What the player saw, one day after the press feedback shipped (#105).
    assert "stayed bright after you let go" in press_release
    assert "dem loslassen hell" in press_release
    # The rule that replaced "counter above zero", and why it is bounded: a
    # real press cannot be staged, so the fix has to hold either way.
    assert "what counts now is movement" in press_release
    assert "that grace is deliberate" in press_release
    # The requirement the installer dropped, and the reason it was never the
    # real one -- a later change must not reinstate the gate on that premise.
    assert "installs without the luajit loader" in press_release
    assert "`goto` statements" in press_release
    # What the player loses without the loader, named rather than implied.
    assert "no preset export or import" in press_release
    assert "full automated suite passes **1727 tests**" in press_release
    assert "all 28" in press_release
    assert ("not checked in game: the pressed look under a real finger"
            in press_release)

    guard_release = source.split("\n## v1.12.6 (2026-11-01)", 1)[1].split(
        "\n## ", 1
    )[0].casefold()
    # What the player met, and the second defect the fix uncovered (#104).
    assert "and its modal guard was" in guard_release
    # The two names that could never match anything. A release that quietly
    # goes back to naming menus in the source loses this.
    assert "are no menu's" in guard_release
    assert "could have known about" in guard_release
    # Why popupActive is not the guard, stated with the case that shows it.
    assert "on the stack. it can only add" in guard_release
    # The fail-closed rule, so a later change cannot soften it into a skip.
    assert "would accelerate unguarded" in guard_release
    # How the non-modal screens are matched, and how many names that leaves.
    assert "by name prefix" in guard_release
    assert "66 names rather than" in guard_release
    # Which EEex binds what, read off the loader rather than release notes.
    assert "302 bindings and 1.3.1 defines 313" in guard_release
    assert "full automated suite passes **1676 tests**" in guard_release
    assert "all 28" in guard_release
    # Both limits that release shipped with, named rather than implied.
    assert "not checked in game: bg:ee/sod and iwd:ee" in guard_release
    assert "there is no 1.2.0 lab" in guard_release

    press_release = source.split("\n## v1.12.5 (2026-10-30)", 1)[1].split(
        "\n## ", 1
    )[0].casefold()
    # What the player reported and what the fix had to be about: the press
    # was there and too quiet to see, not missing (#103).
    assert "a button you press now looks pressed" in press_release
    assert "still outranks a press" in press_release
    # Where the press is read from. The DSL has nothing that says it, so a
    # later rewrite that goes looking for a `.menu` answer finds this first.
    assert "(`framesheld`)" in press_release
    # The route the lab ruled out, pinned so nobody tries it again: the field
    # is writable and reads back, which makes the dead end look like it worked.
    assert ("onto a live button from lua changes **nothing** on screen"
            in press_release)
    # The measurement, and the floor it has to beat -- a whole-screen diff of
    # a running game is mostly animation.
    assert "242 of 255 across 29.5% of its" in press_release
    assert "that floor came out at 0" in press_release
    # The regression that release also carried: one name for the default.
    assert ("an install that had never picked a colour scheme opened on the"
            " wrong" in press_release)
    assert "`bfbot.theme.default_palette`" in press_release
    assert "full automated suite passes **1631 tests**" in press_release
    assert "all 28" in press_release
    assert "not checked in game: a real mouse press" in press_release

    theme_release = source.split("\n## v1.12.4 (2026-10-29)", 1)[1].split(
        "\n## ", 1
    )[0].casefold()
    # The two defects one playthrough turned up, each named by what the player
    # saw rather than the function that was wrong (#102).
    assert ("every colour scheme carried the wrong game's name"
            in theme_release)
    assert ("the footer uses the panel instead of huddling in the middle of it"
            in theme_release)
    # Where the mapping comes from, and the resource it must never be read off
    # again -- deriving it from the engine's UI art shipped it backwards twice.
    assert "the games' own book covers" in theme_release
    assert "bg:ee's is blue slate, bg2:ee's is tan" in theme_release
    # A rename only: the art does not move, and neither does the default.
    assert "no shipped asset byte changes" in theme_release
    assert "the default still opens on the warm" in theme_release
    # The footer's own numbers, so a later change cannot quietly re-crowd it.
    assert "capped at 980px and centred" in theme_release
    assert "capped at 22% of" in theme_release
    assert "falls back to its old 28px" in theme_release
    assert "full automated suite passes **1618 tests**" in theme_release
    assert "all 28" in theme_release
    assert ("not checked in game: switching the colour scheme"
            in theme_release)

    summon_release = source.split("\n## v1.12.3 (2026-10-29)", 1)[1].split(
        "\n## ", 1
    )[0].casefold()
    # What a player met, and the question the filter never asked (#101).
    assert ("buffbot offered a friendly npc's spellbook as if he were a summon"
            in summon_release)
    assert ("never the one that separates a summon from an ally"
            in summon_release)
    # The A/B that settles it belongs in the notes: same creature file, once
    # summoned and once created, is the whole evidence for the new filter.
    assert "m_lsummonedby" in summon_release
    assert ("spawns the same creature file with `createcreatureobject`"
            in summon_release)
    assert "**-1**" in summon_release
    # The deliberate soft edges, so a later change cannot quietly harden them.
    assert ("the filter never hides the player's own summons"
            in summon_release)
    assert "full automated suite passes **1595 tests**" in summon_release
    assert "all 28" in summon_release
    assert ("not checked in game: an item charge or an hla"
            in summon_release)

    toggle_release = source.split("\n## v1.12.2 (2026-10-29)", 1)[1].split(
        "\n## ", 1
    )[0].casefold()
    # The control that was in the wrong place, and the consequence a player
    # reported, rather than the function that was changed (#100).
    assert ("the view toggle sat under the summon row's own controls"
            in toggle_release)
    assert "could not leave the summons view" in toggle_release
    assert ("tab areas went stale when the party or the preset list changed"
            " size" in toggle_release)
    assert "full automated suite passes **1579 tests**" in toggle_release
    # The probe has to be able to fail, so the section records both readings.
    assert "`coverstoggle=none`" in toggle_release
    assert "`coverstoggle=bbs1,bbsempty`" in toggle_release
    assert "all 28" in toggle_release
    assert "not checked in game: a click on the toggle itself" in toggle_release

    layout_release = source.split("\n## v1.12.1 (2026-10-27)", 1)[1].split(
        "\n## ", 1
    )[0].casefold()
    # The three layout defects v1.12.0 shipped with, each named with the
    # symptom a player reported rather than the function that was wrong.
    assert ("captions stayed their own size while their plates shrank"
            in layout_release)
    assert "reserved tab slots left the panel" in layout_release
    assert "the quick-preset menu left its captions behind" in layout_release
    assert "full automated suite passes **1520 tests**" in layout_release
    assert "not checked in game: the six dialogs" in layout_release

    feature_release = source.split("\n## v1.12.0 (2026-10-27)", 1)[1].split(
        "\n## ", 1
    )[0].casefold()
    # v1.12.0 ships the refresh threshold (#84) together with everything that
    # followed it, because the threshold section was written but never tagged.
    assert "icewind dale: enhanced edition support" in feature_release
    assert "a preset can order its own casts, if you ask it to" in feature_release
    assert "the shared plan model" in feature_release
    assert "**f12 preset innates.**" in feature_release
    assert "refresh buffs that are nearly over" in feature_release
    assert "[buffbot] refreshbelow" in feature_release
    assert "repeat counts now repeat buffs under force all" in feature_release
    assert "no save-schema version change" in feature_release
    # The time threshold does not cover Stoneskin's skins, and the dead
    # config.opts.skip field is named rather than quietly left behind.
    assert "stoneskin's real resource is its skins (opcode 218)" in feature_release
    assert "`config.opts.skip` in the save schema is still unused" in feature_release
    assert "full automated suite passes **1463 tests**" in feature_release
    # The threshold's own count is kept as the milestone it was.
    assert "brought the suite to **1300 tests** at the time" in feature_release
    # Force All is a hard override, not a threshold value (#84).
    assert "force all is an unconditional override" in feature_release
    assert "wasted spell slots are accepted deliberately" in feature_release
    assert "lab check, bg2:ee 2.7.3.0 with eeex v1.3.1" in feature_release
    assert "34/34" in feature_release
    assert "not checked in game: the eeex options entry" in feature_release

    fork_release = source.split("\n## v1.11.0 (2026-10-24)", 1)[1].split(
        "\n## ", 1
    )[0].casefold()
    assert "optional 2x/4x temporary simulation speed" in fork_release
    assert "derives from pecca's infinity ui++, used with permission" in fork_release
    assert "**1166 automated tests pass**" in fork_release
    assert "hidden native bg2:ee 2.7.3.0 / eeex 1.3.1 labs" in fork_release
    assert "not checked in game: the column headers and the control artwork" in fork_release

    notice_release = source.split("\n## v1.10.1 (2026-10-20)", 1)[1].split(
        "\n## ", 1
    )[0].casefold()
    assert 'now shows the "combat detected - casting stopped"' in notice_release
    assert "eeex_sprite_displaystringhead`, which no eeex release defines" in notice_release
    assert "full automated suite passes **673 tests**" in notice_release
    assert "lab check, eet 2.7.3.0 with eeex v1.3.1" in notice_release
    assert "not checked in game: a real combat stop during a buff run" in notice_release

    item_release = source.split("\n## v1.10.0 (2026-10-06)", 1)[1].split(
        "\n## ", 1
    )[0].casefold()
    assert "each f8 use item buff power" in item_release
    assert "existing spell and item presets remain supported" in item_release
    assert "full automated suite passes **652 tests**" in item_release
    assert "no deployment or live-game validation has been performed" in item_release
    assert "maintainer explicitly deferred playtesting until after release" in item_release

    stable_release = source.split("\n## v1.9.0 (2026-09-27)", 1)[1].split(
        "\n## ", 1
    )[0].casefold()
    assert "no gameplay or save-format changes" in stable_release
    assert "existing presets remain compatible" in stable_release
    assert "5e spellcasting compatibility remains explicitly experimental" in stable_release
    assert "full automated suite passes **535 tests**" in stable_release
    assert "no new in-game testing was performed" in stable_release
    assert "playtest evidence and compatibility limits are unchanged" in stable_release

    five_e_release = source.split("\n## v1.9.0-alpha (2026-09-21)", 1)[1].split(
        "\n## ", 1
    )[0].casefold()
    assert "experimental 5e spellcasting compatibility" in five_e_release
    assert "full automated suite passes **535 tests**" in five_e_release
    assert "user playtest" in five_e_release
    assert "eeex 1.2.0/luajit and 5e spellcasting 2.7.2" in five_e_release
    assert "short arcane buff preset with quick cast worked well" in five_e_release
    assert "one-second refresh still applies" in five_e_release
    assert "exact shared-slot consumption/exhaustion" in five_e_release
    assert "were not fully playtested" in five_e_release
    assert "automated coverage does not replace those checks" in five_e_release

    identification_release = source.split("\n## v1.8.4-alpha", 1)[1].split(
        "\n## ", 1
    )[0].casefold()
    assert "unidentified items stay hidden" in identification_release
    assert "preset lists or the add picker" in identification_release
    assert "mixed stacks count only identified copies" in identification_release
    assert "full automated suite passes **489 tests**" in identification_release
    assert "in-game validation is pending" in identification_release
    assert "bg1ee, bg2ee" in identification_release
    assert "`bfbot.test.runall()` suite were not run" in identification_release

    availability_release = source.split("\n## v1.8.3-alpha", 1)[1].split(
        "\n## ", 1
    )[0].casefold()
    assert "unavailable or exhausted spells" in availability_release
    assert "stay greyed out" in availability_release
    assert "enabled or disabled" in availability_release
    assert "casting still requires live availability" in availability_release
    assert "full automated suite passes **457 tests**" in availability_release
    assert "live bg2:ee validation" in availability_release
    assert "the user confirmed the behavior works" in availability_release
    assert "bg1ee, the broader compatibility matrix" in availability_release
    assert "`bfbot.test.runall()` suite were not rerun" in availability_release

    marker_release = source.split("\n## v1.8.2-alpha", 1)[1].split(
        "\n## ", 1
    )[0]
    marker_normalized = marker_release.casefold()

    assert "permanent administrative residue" in marker_normalized
    assert "opcode-282/328 state markers" in marker_normalized
    assert "resource-driven rather than specific to free action" in marker_normalized
    assert "markerless spells" in marker_normalized
    assert "item behavior is unchanged" in marker_normalized
    assert "full automated suite passes **456 tests**" in marker_normalized
    assert "live bg2:ee validation" in marker_normalized
    assert "death ward independently activating shared state 67" in marker_normalized
    assert "cast: 1 | skipped: 0" in marker_normalized
    assert "reporter's complete bg:ee/gog/eeex v1.0 mod stack" in marker_normalized
    assert "three-recipient queue" in marker_normalized

    translation_release = source.split("\n## v1.8.1-alpha", 1)[1].split(
        "\n## ", 1
    )[0]
    translation_normalized = translation_release.casefold()

    assert "nine complete language catalogs" in translation_normalized
    assert "italian was contributed and tested in game" in translation_normalized
    assert "six other new catalogs began as ai-authored translations" in translation_normalized
    assert "german reviewed by the german-speaking maintainer" in translation_normalized
    assert "native-speaker corrections remain welcome" in translation_normalized
    assert "full automated suite passes **450 tests**" in translation_normalized
    assert "have not been validated in game" in translation_normalized
    assert "alternate resolutions/fonts" in translation_normalized

    localization_release = source.split("\n## v1.8.0-alpha", 1)[1].split(
        "\n## ", 1
    )[0]
    normalized = localization_release.casefold()

    assert "native startup crash" in normalized
    assert "infinity_fetchstring" in normalized
    assert "file-backed" in normalized
    assert "override/bfbot_l10n.tra" in normalized
    assert "@200" in localization_release and "@207" in localization_release
    assert "bfbot_strrefs.txt" in normalized
    assert "WeiDU 249" in localization_release
    assert "map-backed candidate migration" in normalized
    assert "ownership" in normalized and "restor" in normalized
    assert "full automated suite passes **408 tests**" in normalized
    assert "live validation (2026-08-22)" in normalized
    assert "copy copy" in normalized
    assert "readable cjk" in normalized
    assert "tested resolution/font" in normalized
    assert "stone-button captions" in normalized
    assert "engine's default size" in normalized
    assert "automated english startup" in normalized
    assert "no explicit english visual sign-off" in normalized
    assert "still pending" in normalized
    for pending in (
        "interaction/casting matrix",
        "project image",
        "non-ascii import/export",
        "save/reload",
        "area-transition",
        "bg1ee",
        "eet",
        "alternate resolutions",
        "project infinity",
    ):
        assert pending in normalized


def test_all_literal_runtime_localization_keys_exist_and_dynamic_calls_are_explicit():
    runtime_keys = {
        semantic_key
        for semantic_key, _ in runtime_catalog_contract().values()
    }
    assert not any(key.startswith("installer.") for key in runtime_keys)
    sources = {
        path: path.read_text(encoding="utf-8")
        for path in (
            MAIN_PATH,
            EXEC_PATH,
            INNATE_PATH,
            UI_PATH,
            THEME_PATH,
            MENU_PATH,
            PERSIST_PATH,
        )
    }
    literal_call = re.compile(
        r"BfBot\.L10N\.(?:Get|Format)\(\s*(['\"])([a-z][a-z0-9_.]*)\1"
    )
    any_call = re.compile(r"BfBot\.L10N\.(?:Get|Format)\(\s*([^\s,)]+)")

    used_keys: set[str] = set()
    for path, source in sources.items():
        used_keys.update(match.group(2) for match in literal_call.finditer(source))
        for match in any_call.finditer(source):
            first_arg = match.group(1)
            assert first_arg[:1] in {'"', "'"}, (
                f"dynamic localization key in {path}: {first_arg}; "
                "use a literal key or an explicit checked mapping"
            )

    assert used_keys <= runtime_keys
    assert {
        "feedback.no_luajit",
        "feedback.combat_stopped",
        "feedback.cast_timeout",
        "ui.title.preset",
        "ui.title.summons",
        "ui.title.summon_preset",
        "ui.delete_preset_confirm",
        "ui.repeat.compact",
        "ui.lock.compact",
        "options.text_size_large",
    } <= used_keys


def test_menu_has_no_static_alphabetic_player_labels_or_legacy_markers():
    source = MENU_PATH.read_text(encoding="utf-8")
    static_text = re.compile(r'(?m)^\s*text\s+(["\'])(.*?)\1\s*$')
    allowed_symbols = {"///", "<", ">"}

    for match in static_text.finditer(source):
        value = match.group(2)
        assert value in allowed_symbols or not re.search(r"[A-Za-z]", value), (
            f"static player-facing menu label is not localized: {value!r}"
        )
    assert "BFBOTUITRA_" not in source
    assert not re.search(r"(?<![A-Za-z0-9_])@\d+", source)


def test_menu_localization_keeps_actions_and_widget_bindings_language_neutral():
    source = MENU_PATH.read_text(encoding="utf-8")
    bindings = [line for line in source.splitlines()
                if re.match(r"^\s*(?:action|actionAlt|table|var)\b", line)]
    assert bindings
    assert all("L10N" not in line for line in bindings)
    assert 'table       "buffbot_visibleSpells"' in source
    assert 'var         "buffbot_visibleSelectedRow"' in source


def _menu_block(source: str, name: str) -> str:
    marker = f'name    "{name}"'
    marker_pos = source.index(marker)
    start = source.rfind("\nmenu\n{", 0, marker_pos)
    end = source.find("\nmenu\n{", marker_pos)
    assert start >= 0
    return source[start : end if end >= 0 else len(source)]


def test_spell_picker_name_column_keeps_dynamic_color_binding():
    picker = _menu_block(
        MENU_PATH.read_text(encoding="utf-8"), "BUFFBOT_SPELLPICKER"
    )
    name_expression = (
        'text lua "buffbot_pickerSpells[rowNumber] and '
        'buffbot_pickerSpells[rowNumber].name or \'\'"'
    )
    name_pos = picker.index(name_expression)
    label_end = picker.index("\n\t\t\t}", name_pos)
    name_label = picker[name_pos:label_end]

    assert (
        'text color lua "BfBot.UI._PickerNameColor(rowNumber)"'
        in name_label
    )


def test_spell_picker_count_expression_is_nil_safe_for_header_rows():
    picker = _menu_block(
        MENU_PATH.read_text(encoding="utf-8"), "BUFFBOT_SPELLPICKER"
    )
    count_expressions = re.findall(
        r'(?m)^\s*text lua "([^"\n]*buffbot_pickerSpells\[rowNumber\]'
        r'\.count[^"\n]*)"\s*$',
        picker,
    )
    assert len(count_expressions) == 1

    runtime = LuaRuntime(unpack_returned_tuples=True)
    runtime.execute(
        "buffbot_pickerSpells = { { isHeader = 1 } }; rowNumber = 1"
    )
    assert runtime.eval(count_expressions[0]) == ""

    runtime.execute("buffbot_pickerSpells[1] = { count = 3 }")
    assert runtime.eval(count_expressions[0]) == "x3"


def test_menu_lua_text_tooltip_action_and_enabled_chunks_compile_under_luajit():
    source = MENU_PATH.read_text(encoding="utf-8")
    runtime = LuaRuntime(unpack_returned_tuples=True)
    compile_chunk = runtime.eval(
        "function(source) local chunk, err = loadstring(source); return chunk, err end"
    )
    expression_props = re.findall(
        r'(?m)^\s*(?:text\s+lua|tooltip\s+lua|enabled|clickable\s+lua)\s+"([^"]*)"',
        source,
    )
    statement_props = re.findall(
        r'(?m)^\s*(?:action|actionAlt|actionDrag|onopen|onclose)\s+"([^"]*)"',
        source,
    )
    assert expression_props
    assert statement_props
    for expression in expression_props:
        chunk, error = compile_chunk("return " + expression)
        assert chunk is not None, f"menu expression failed to compile: {expression}: {error}"
    for statements in statement_props:
        chunk, error = compile_chunk(statements)
        assert chunk is not None, f"menu action failed to compile: {statements}: {error}"


def test_known_player_display_sinks_use_localization_not_raw_reason_codes():
    main = MAIN_PATH.read_text(encoding="utf-8")
    execution = EXEC_PATH.read_text(encoding="utf-8")
    innate = INNATE_PATH.read_text(encoding="utf-8")
    ui = UI_PATH.read_text(encoding="utf-8")

    assert 'Infinity_DisplayString("BuffBot:' not in main
    assert '_NotifyLeader("' not in execution
    assert (
        'BfBot.Exec._NotifyLeader(BfBot.L10N.Get("feedback.combat_stopped"))'
        in execution
    )
    assert (
        'BfBot.Exec._NotifyLeader(BfBot.L10N.Get("feedback.cast_timeout"))'
        in execution
    )
    assert 'BfBot._Display("BuffBot:' not in innate
    # ToggleDebug is an intentionally untranslated developer diagnostic.
    ui_without_debug = re.sub(
        r'BfBot\._Display\("BuffBot: Debug mode "[^\n]+', "", ui
    )
    assert 'BfBot._Display("BuffBot:' not in ui_without_debug
    assert 'Infinity_DisplayString("BuffBot:' not in ui
    assert 'reason == "not locally controlled"' not in ui
    assert 'reason == "puppet-locked"' not in ui
    assert '"empty queue"' not in execution
    assert '"no valid entries after expansion"' not in execution
    assert 'return false, "already running"' not in execution


def test_all_eeex_options_strings_come_from_runtime_localization():
    source = THEME_PATH.read_text(encoding="utf-8")
    # Every `options.*` key in the catalog, not a fixed id range: an option
    # added later lands at the next free id, which is nowhere near the block
    # the first ones took.
    expected = {key for key in CATALOG_SCHEMA.values()
                if key.startswith("options.")}
    assignments = re.findall(
        r"uiStrings\.[A-Za-z0-9_]+\s*=\s*"
        r"BfBot\.L10N\.Get\(\s*['\"]([a-z][a-z0-9_.]*)['\"]\s*\)",
        source,
    )
    actual = set(assignments)
    assert len(assignments) == len(expected)
    assert actual == expected


def test_per_frame_menu_text_helpers_use_precomputed_or_cached_templates():
    source = UI_PATH.read_text(encoding="utf-8")
    for helper in (
        "_VariantBtnText",
        "_TargetBtnText",
        "_RepeatButtonText",
        "_RepeatTooltip",
        "_ForceRecastTooltip",
    ):
        start = source.index(f"function BfBot.UI.{helper}(")
        end = source.find("\nfunction BfBot.UI.", start + 1)
        body = source[start : end if end >= 0 else len(source)]
        assert "BfBot.L10N.Format" not in body, (
            f"{helper} is evaluated every frame; precompute or cache its template"
        )
