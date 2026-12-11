"""Multiplayer guest preset persistence tests across save loads and restarts.

In multiplayer, only the host writes BALDUR.gam, so host-written marshal
records overwrite every party slot on load. These tests verify BfBot.Mp host /
guest detection and BfBot.Persist's 3-tier guest store (RAM cache,
buffbot_mp_guest.lua on disk, hex-encoded baldur.ini fallback for non-LuaJIT).
"""

from __future__ import annotations

import re
from pathlib import Path

import pytest
from lupa.luajit21 import LuaRuntime


ROOT = Path(__file__).resolve().parents[1]
MODULES = ["BfBotCor", "BfBotLoc", "BfBotThm", "BfBotCls", "BfBotMp",
           "BfBotPer", "BfBotExe", "BfBotInn", "BfBotUI"]
SOURCES = {name: (ROOT / f"buffbot/{name}.lua").read_text(encoding="utf-8")
           for name in MODULES}


def build_mp_world(tmp_path: Path, *, no_io: bool = False) -> LuaRuntime:
    game_dir = tmp_path / "game"
    (game_dir / "override" / "bfbot_presets").mkdir(parents=True)
    lua = LuaRuntime(unpack_returned_tuples=True)
    lua.globals().T_ROOT = game_dir.as_posix()
    lua.execute(r"""
    T_Out = {}
    T_Ini = {}
    T_IniWrites = 0
    function T_IniSection(section)
        T_Ini[section] = T_Ini[section] or {}
        return T_Ini[section]
    end
    Infinity_DisplayString = function(msg) T_Out[#T_Out + 1] = tostring(msg) end
    Infinity_GetINIString = function(section, key, default)
        local v = T_IniSection(section)[key]
        if v == nil then return default end
        return v
    end
    Infinity_GetINIValue = function(section, key, default)
        local v = T_IniSection(section)[key]
        if v == nil then return default end
        return tonumber(tostring(v):match("^%s*([-+]?%d+)")) or 0
    end
    Infinity_SetINIValue = function(section, key, value)
        if type(value) == "number" and value == math.floor(value) then
            value = string.format("%d", value)
        end
        T_IniSection(section)[key] = tostring(value)
        T_IniWrites = T_IniWrites + 1
    end
    Infinity_RemoveINIEntry = function(section, key)
        T_IniSection(section)[key] = nil
        T_IniWrites = T_IniWrites + 1
    end
    Infinity_GetScreenSize = function() return 1920, 1080 end
    Infinity_SetArea = function() end
    Infinity_PushMenu = function() end
    Infinity_PopMenu = function() end
    Infinity_IsMenuOnStack = function() return 0 end
    Infinity_FetchString = function(ref) return "String " .. tostring(ref) end
    T_Clock = 10000
    Infinity_GetClockTicks = function()
        T_Clock = T_Clock + 2500
        return T_Clock
    end
    EEex_Resource_Demand = function() return nil end
    EEex_IsBitUnset = function(v, b) return math.floor(v / 2 ^ b) % 2 == 0 end
    EEex_IsBitSet = function(v, b) return not EEex_IsBitUnset(v, b) end
    EEex_SetBit = function(v, b)
        if EEex_IsBitSet(v, b) then return v end
        return v + 2 ^ b
    end
    EEex_BAnd = function(a, b)
        local r, bit = 0, 1
        while a > 0 and b > 0 do
            if a % 2 == 1 and b % 2 == 1 then r = r + bit end
            a, b, bit = math.floor(a / 2), math.floor(b / 2), bit * 2
        end
        return r
    end
    EEex_BOr = function(a, b)
        local r, bit = 0, 1
        while a > 0 or b > 0 do
            if (a % 2 == 1) or (b % 2 == 1) then r = r + bit end
            a, b, bit = math.floor(a / 2), math.floor(b / 2), bit * 2
        end
        return r
    end
    EEex_BNot = function(a) return -a - 1 end
    EEex_Utility_IterateCPtrList = function() end
    EEex_GameObject_ApplyEffect = function() end
    EEex_Sprite_AddMarshalHandlers = function() end
    EEex_Sprite_AddLoadedListener = function() end
    EEex_Sprite_AddQuickListsCheckedListener = function() end
    EEex_Sprite_AddQuickListCountsResetListener = function() end
    EEex_Sprite_AddQuickListNotifyRemovedListener = function() end
    EEex_Menu_AddAfterMainFileLoadedListener = function() end
    EEex_Menu_AddWindowSizeChangedListener = function() end
    EEex_Key_AddPressedListener = function() end

    T_DestroyedListeners = {}
    EEex_GameState_AddDestroyedListener = function(fn)
        T_DestroyedListeners[#T_DestroyedListeners + 1] = fn
    end
    function T_FireGameDestroyed()
        for _, fn in ipairs(T_DestroyedListeners) do fn() end
    end

    T_MarshalHandlers = {}
    EEex_Sprite_AddMarshalHandlers = function(name, exporter, importer)
        T_MarshalHandlers[name] = { exporter = exporter, importer = importer }
    end

    do
        local realOpen = io.open
        io.open = function(path, mode)
            local p = tostring(path):gsub("\\", "/")
            if not p:match("^%a:") and p:sub(1, 1) ~= "/" then
                return realOpen(T_ROOT .. "/" .. p, mode)
            end
            return realOpen(p, mode)
        end
    end

    T_Ctrl = { [0] = 1, [1] = 2, [2] = 2, [3] = 1, [4] = 1, [5] = 1 }
    T_Network = {
        m_bConnectionEstablished = 1,
        m_bIsHost = 0,
        m_idLocalPlayer = 2,
    }
    EEex_EngineGlobal_CBaldurChitin = {
        cNetwork = T_Network,
        m_pObjectGame = {
            m_worldTime = { m_gameTime = 1000 },
            m_multiPlayerSettings = {
                m_pnCharacterControlledByPlayer = {
                    get = function(_, idx) return T_Ctrl[idx] or 0 end,
                },
            },
        },
    }

    T_Party = {}
    T_Aux = {}
    function T_AddMember(slot, charIdx, name, deathVar, unseated)
        local sprite = {
            name = name, m_sName = name, m_id = 100 + slot,
            m_scriptName = deathVar or "", index = charIdx,
            unseated = unseated or false,
            m_baseStats = { m_generalState = 0, m_colors = { get = function() return 0 end } },
            m_derivedStats = { m_generalState = 0 },
            m_timedEffectList = {}, m_equipedEffectList = {},
        }
        function sprite:getName() return self.name end
        function sprite:getActiveStats() return self.m_derivedStats end
        function sprite:getSpellState() return false end
        if not unseated then
            T_Party[slot] = sprite
        end
        return sprite
    end
    EEex_Sprite_GetInPortrait = function(slot) return T_Party[slot] end
    EEex_Sprite_GetCharacterIndex = function(s)
        if not s or s.unseated then return -1 end
        return s.index
    end
    EEex_Sprite_GetPortraitIndex = function(s)
        if not s or s.unseated then return -1 end
        for slot = 0, 5 do
            if T_Party[slot] == s then return slot end
        end
        return -1
    end
    EEex_GetUDAux = function(s)
        if not T_Aux[s] then T_Aux[s] = {} end
        return T_Aux[s]
    end
    EEex_Sprite_GetKnownInnateSpellsIterator = function()
        return function() end
    end
    """)
    if no_io:
        lua.execute("BfBot = BfBot or {}; BfBot._noIO = 1; io = nil")
    for name in MODULES:
        lua.execute(SOURCES[name])
    lua.execute(r"""
    BfBot.Scan = {
        Invalidate = function() end,
        InvalidateAll = function() end,
        InvalidateSummons = function() end,
        GetCastableSpells = function(sprite)
            return {
                SPWI305 = {
                    resref = "SPWI305", count = 2, kind = "spl", durCat = "long",
                    duration = 3600, name = "Haste", level = 3, spellType = 1,
                    class = { isBuff = true, isAoE = true, isSelfOnly = false, defaultTarget = "p" },
                },
                SPWI408 = {
                    resref = "SPWI408", count = 1, kind = "spl", durCat = "short",
                    duration = 60, name = "Stoneskin", level = 4, spellType = 1,
                    class = { isBuff = true, isAoE = false, isSelfOnly = true, defaultTarget = "s" },
                },
                SPPR101 = {
                    resref = "SPPR101", count = 1, kind = "spl", durCat = "long",
                    duration = 300, name = "Bless", level = 1, spellType = 2,
                    class = { isBuff = true, isAoE = true, isSelfOnly = false, defaultTarget = "p" },
                },
                SPWI703 = {
                    resref = "SPWI703", count = 1, kind = "spl", durCat = "short",
                    duration = 60, name = "Project Image", level = 7, spellType = 1,
                    isProjectImage = 1,
                    class = { isBuff = true, isAoE = false, isSelfOnly = true, defaultTarget = "s" },
                },
            }, 4
        end,
        GetAlliedSummons = function() return {} end,
    }
    BfBot.Persist.Init()
    """)
    return lua


def reload_modules_fresh_process(lua: LuaRuntime, *, no_io: bool = False) -> None:
    """Simulate a full process restart while preserving disk files and T_Ini."""
    lua.execute("BfBot = nil; T_Party = {}; T_Aux = {}; T_DestroyedListeners = {}")
    if no_io:
        lua.execute("BfBot = { _noIO = 1 }")
    for name in MODULES:
        lua.execute(SOURCES[name])
    lua.execute(r"""
    BfBot.Scan = {
        Invalidate = function() end,
        InvalidateAll = function() end,
        InvalidateSummons = function() end,
        GetCastableSpells = function() return {}, 0 end,
        GetAlliedSummons = function() return {} end,
    }
    BfBot.Persist.Init()
    """)


def test_mp_guest_survives_host_import_overwrite_and_aligns_quick_menu(tmp_path: Path) -> None:
    lua = build_mp_world(tmp_path)
    lua.execute(r"""
    T_AddMember(0, 0, "HostChar", "")
    local guest = T_AddMember(1, 1, "GuestMage", "GUESTMAGE")

    assert(BfBot.Mp.IsMpHost() == false)
    assert(BfBot.Mp.IsMpGuest() == true)

    -- Guest configures spells, targets, priorities, repeats, variants, custom preset, toggles.
    local customIdx = BfBot.Persist.CreatePresetAll("Boss Prep")
    assert(customIdx == 3)
    BfBot.Persist.SetSpellEnabled(guest, 1, "SPWI305", 1, "spl")
    BfBot.Persist.SetSpellTarget(guest, 1, "SPWI305", { "HostChar", "GuestMage" })
    BfBot.Persist.SetSpellPriority(guest, 1, "SPWI305", 1)
    BfBot.Persist.SetSpellRepeat(guest, 1, "SPWI305", 4, "spl")
    BfBot.Persist.SetSpellVariant(guest, 1, "SPWI305", "SPWI305B", "spl")
    BfBot.Persist.SetQuickCastAll(1, 2)
    BfBot.Persist.SetAutoOrderAll(1, 1)
    BfBot.Persist.SetClonesAll(1, 1)
    BfBot.Persist.SetActivePreset(guest, 3)

    -- Simulate Load Game: sprites destroyed, fresh sprites created with Host defaults in BALDUR.gam.
    T_FireGameDestroyed()
    T_Party = {}
    T_Aux = {}
    local host2 = T_AddMember(0, 0, "HostChar", "")
    local guest2 = T_AddMember(1, 1, "GuestMage", "GUESTMAGE")
    for _, s in ipairs({ host2, guest2 }) do
        local hostDefault = BfBot.Persist.GetDefaultConfig()
        hostDefault.presets[1].spells.SPWI305 = {
            kind = "spl", on = 0, tgt = "s", pri = 99, rep = 1, lock = 0,
        }
        BfBot.Persist._Import(s, { cfg = hostDefault })
    end

    -- Safety tick / GetConfig triggers SyncMpGuestRestore.
    BfBot.Exec._SafetyTick()
    """)

    assert lua.eval("BfBot.Persist.GetConfig(T_Party[1]).ap") == 3
    assert lua.eval("BfBot.Persist.GetPreset(T_Party[1], 3).name") == "Boss Prep"
    assert lua.eval("BfBot.Persist.GetPreset(T_Party[1], 1).spells.SPWI305.on") == 1
    assert lua.eval("BfBot.Persist.GetPreset(T_Party[1], 1).spells.SPWI305.rep") == 4
    assert lua.eval("BfBot.Persist.GetPreset(T_Party[1], 1).spells.SPWI305.var") == "SPWI305B"
    assert list(lua.eval("BfBot.Persist.GetPreset(T_Party[1], 1).spells.SPWI305.tgt").values()) == ["HostChar", "GuestMage"]
    assert lua.eval("BfBot.Persist.GetQuickCast(T_Party[1], 1)") == 2
    assert lua.eval("BfBot.Persist.GetAutoOrder(T_Party[1], 1)") == 1
    assert lua.eval("BfBot.Persist.GetClonesFor(T_Party[1], 1)") == 1
    # Host protagonist preset headers aligned so Quick Menu + Summons tabs match Guest's presets
    assert lua.eval("BfBot.Persist.GetPreset(T_Party[0], 3).name") == "Boss Prep"
    assert lua.eval("BfBot.Persist.GetQuickCast(T_Party[0], 1)") == 2
    assert lua.eval("BfBot.Persist.GetAutoOrder(T_Party[0], 1)") == 1
    assert lua.eval("BfBot.Persist.GetClonesFor(T_Party[0], 1)") == 1

    # Opening UI as guest lands on GuestMage (slot 1), not HostChar (slot 0)
    lua.execute("BfBot.UI._OnOpen()")
    assert lua.eval("BfBot.UI._charSlot") == 1


def test_mp_guest_disk_file_roundtrip_across_full_game_restart(tmp_path: Path) -> None:
    lua = build_mp_world(tmp_path)
    lua.execute(r"""
    T_AddMember(0, 0, "HostPC", "")
    local g = T_AddMember(1, 1, "GuestCleric", "GCLERIC")
    BfBot.Persist.SetSpellEnabled(g, 1, "SPPR101", 1, "spl")
    BfBot.Persist.SetSpellRepeat(g, 1, "SPPR101", 5, "spl")
    """)

    guest_file = tmp_path / "game/buffbot_mp_guest.lua"
    assert guest_file.is_file()
    # Must NOT sit inside override/
    assert not (tmp_path / "game/override/buffbot_mp_guest.lua").exists()

    # Full game restart (fresh Lua VM state)
    reload_modules_fresh_process(lua)
    lua.execute(r"""
    local h2 = T_AddMember(0, 0, "HostPC", "")
    local g2 = T_AddMember(1, 1, "GuestCleric", "GCLERIC")
    BfBot.Persist._Import(h2, { cfg = BfBot.Persist.GetDefaultConfig() })
    BfBot.Persist._Import(g2, { cfg = BfBot.Persist.GetDefaultConfig() })
    """)
    assert lua.eval("BfBot.Persist.GetPreset(T_Party[1], 1).spells.SPPR101.on") == 1
    assert lua.eval("BfBot.Persist.GetPreset(T_Party[1], 1).spells.SPPR101.rep") == 5


def test_mp_guest_non_luajit_hex_ini_fallback_roundtrip(tmp_path: Path) -> None:
    lua = build_mp_world(tmp_path, no_io=True)
    lua.execute(r"""
    T_AddMember(0, 0, "HostPC", "")
    local g = T_AddMember(1, 1, "GuestMage", "GMAGE")
    BfBot.Persist.SetSpellEnabled(g, 1, "SPWI408", 1, "spl")
    BfBot.Persist.SetSpellRepeat(g, 1, "SPWI408", 3, "spl")
    """)
    hex_val = lua.eval("T_IniSection('BuffBot').MpGuestStore")
    assert isinstance(hex_val, str) and len(hex_val) > 0
    assert re.fullmatch(r"[0-9A-F]+", hex_val)

    reload_modules_fresh_process(lua, no_io=True)
    lua.execute(r"""
    T_AddMember(0, 0, "HostPC", "")
    T_AddMember(1, 1, "GuestMage", "GMAGE")
    """)
    assert lua.eval("BfBot.Persist.GetPreset(T_Party[1], 1).spells.SPWI408.on") == 1
    assert lua.eval("BfBot.Persist.GetPreset(T_Party[1], 1).spells.SPWI408.rep") == 3


def test_mp_guest_isolates_multiple_campaigns_by_protagonist(tmp_path: Path) -> None:
    lua = build_mp_world(tmp_path)
    lua.execute(r"""
    T_AddMember(0, 0, "CampaignAlpha", "")
    local gA = T_AddMember(1, 1, "SharedGuest", "")
    BfBot.Persist.SetSpellRepeat(gA, 1, "SPWI305", 4, "spl")

    T_FireGameDestroyed()
    T_Party = {}
    T_Aux = {}
    T_AddMember(0, 0, "CampaignBeta", "")
    local gB = T_AddMember(1, 1, "SharedGuest", "")
    BfBot.Persist.SetSpellRepeat(gB, 1, "SPWI305", 2, "spl")

    -- Reload Alpha: must still have 4, not Beta's 2
    T_FireGameDestroyed()
    T_Party = {}
    T_Aux = {}
    T_AddMember(0, 0, "CampaignAlpha", "")
    T_AddMember(1, 1, "SharedGuest", "")
    """)
    assert lua.eval("BfBot.Persist.GetSpellRepeat(T_Party[1], 1, 'SPWI305')") == 4


def test_mp_guest_tracks_character_across_portrait_reorder(tmp_path: Path) -> None:
    lua = build_mp_world(tmp_path)
    lua.execute(r"""
    T_AddMember(0, 0, "HostPC", "")
    local g = T_AddMember(1, 1, "GuestRogue", "GROGUE")
    BfBot.Persist.SetSpellEnabled(g, 2, "SPWI408", 1, "spl")

    -- Reload with portrait slots swapped (GuestRogue now portrait slot 3, still join order 1)
    T_FireGameDestroyed()
    T_Party = {}
    T_Aux = {}
    T_Ctrl = { [0] = 1, [1] = 2, [2] = 1 }
    T_AddMember(0, 0, "HostPC", "")
    T_AddMember(2, 2, "NewCompanion", "NEWCOMP")
    local gMoved = T_AddMember(3, 1, "GuestRogue", "GROGUE")
    BfBot.Persist._Import(gMoved, { cfg = BfBot.Persist.GetDefaultConfig() })
    """)
    assert lua.eval("BfBot.Persist.GetPreset(T_Party[3], 2).spells.SPWI408.on") == 1


def test_mp_guest_disambiguates_duplicate_display_names(tmp_path: Path) -> None:
    lua = build_mp_world(tmp_path)
    lua.execute(r"""
    T_AddMember(0, 0, "HostPC", "")
    T_Ctrl = { [0] = 1, [1] = 2, [2] = 2 }
    local f1 = T_AddMember(1, 1, "Fighter", "")
    local f2 = T_AddMember(2, 2, "Fighter", "")
    BfBot.Persist.SetSpellRepeat(f1, 1, "SPWI305", 2, "spl")
    BfBot.Persist.SetSpellRepeat(f2, 1, "SPWI305", 5, "spl")

    T_FireGameDestroyed()
    T_Party = {}
    T_Aux = {}
    T_AddMember(0, 0, "HostPC", "")
    local r1 = T_AddMember(1, 1, "Fighter", "")
    local r2 = T_AddMember(2, 2, "Fighter", "")
    BfBot.Persist._Import(r1, { cfg = BfBot.Persist.GetDefaultConfig() })
    BfBot.Persist._Import(r2, { cfg = BfBot.Persist.GetDefaultConfig() })
    """)
    assert lua.eval("BfBot.Persist.GetSpellRepeat(T_Party[1], 1, 'SPWI305')") == 2
    assert lua.eval("BfBot.Persist.GetSpellRepeat(T_Party[2], 1, 'SPWI305')") == 5


def test_mp_guest_clone_summon_presets_survive_without_clobbering_host(tmp_path: Path) -> None:
    lua = build_mp_world(tmp_path)
    lua.execute(r"""
    local host = T_AddMember(0, 0, "HostPC", "")
    local guest = T_AddMember(1, 1, "GuestMage", "")

    local gSum = BfBot.Persist.GetSummonPreset("clone:GuestMage", 1)
    gSum.spells.SPWI305 = { on = 1, tgt = "s", pri = 1, rep = 3 }
    BfBot.Persist.NotifyMpGuestSummonEdited("clone:GuestMage")

    -- Reload: Host BALDUR.gam carries Host's own clone preset AND stale GuestMage clone preset
    T_FireGameDestroyed()
    T_Party = {}
    T_Aux = {}
    local host2 = T_AddMember(0, 0, "HostPC", "")
    T_AddMember(1, 1, "GuestMage", "")
    local hostCfg = BfBot.Persist.GetDefaultConfig()
    hostCfg.summons["clone:HostPC"] = {
        presets = { [1] = { qc = 2, spells = { SPPR101 = { on = 1, tgt = "p", pri = 1, rep = 1 } } } }
    }
    hostCfg.summons["clone:GuestMage"] = {
        presets = { [1] = { qc = 0, spells = { SPWI305 = { on = 0, tgt = "s", pri = 9, rep = 1 } } } }
    }
    BfBot.Persist._Import(host2, { cfg = hostCfg })
    """)
    assert lua.eval("BfBot.Persist.PeekSummonPreset('clone:GuestMage', 1).spells.SPWI305.on") == 1
    assert lua.eval("BfBot.Persist.PeekSummonPreset('clone:GuestMage', 1).spells.SPWI305.rep") == 3
    assert lua.eval("BfBot.Persist.PeekSummonPreset('clone:HostPC', 1).qc") == 2
    assert lua.eval("BfBot.Persist.PeekSummonPreset('clone:HostPC', 1).spells.SPPR101.on") == 1


def test_mp_guest_mid_unmarshal_unseated_sprites_never_overwrite_saved_store(tmp_path: Path) -> None:
    lua = build_mp_world(tmp_path)
    lua.execute(r"""
    T_AddMember(0, 0, "HostPC", "")
    local g = T_AddMember(1, 1, "GuestMage", "GMAGE")
    BfBot.Persist.SetSpellRepeat(g, 1, "SPWI305", 4, "spl")

    -- Simulate 2.7.3.0 unmarshal before sprites are seated (portrait/char index == -1)
    T_FireGameDestroyed()
    T_Party = {}
    T_Aux = {}
    local unseatedHost = T_AddMember(0, 0, "HostPC", "", true)
    local unseatedGuest = T_AddMember(1, 1, "GuestMage", "GMAGE", true)
    BfBot.Persist._Import(unseatedHost, { cfg = BfBot.Persist.GetDefaultConfig() })
    BfBot.Persist._Import(unseatedGuest, { cfg = BfBot.Persist.GetDefaultConfig() })
    assert(BfBot.Persist.SyncMpGuestRestore() == false)
    assert(BfBot.Persist.SaveMpGuestParty(unseatedGuest) == false)

    -- Now seat them
    unseatedHost.unseated = false
    unseatedGuest.unseated = false
    T_Party[0] = unseatedHost
    T_Party[1] = unseatedGuest
    """)
    assert lua.eval("BfBot.Persist.GetSpellRepeat(T_Party[1], 1, 'SPWI305')") == 4


def test_mp_guest_arbitration_handover_hydrates_mid_session(tmp_path: Path) -> None:
    lua = build_mp_world(tmp_path)
    lua.execute(r"""
    T_AddMember(0, 0, "HostPC", "")
    local companion = T_AddMember(1, 1, "Jaheira", "JAHEIRA")
    BfBot.Persist.SetSpellRepeat(companion, 1, "SPPR101", 4, "spl")

    -- Reload where Host initially controls Jaheira (T_Ctrl[1] = 1)
    T_FireGameDestroyed()
    T_Party = {}
    T_Aux = {}
    T_Ctrl = { [0] = 1, [1] = 1 }
    T_AddMember(0, 0, "HostPC", "")
    local j2 = T_AddMember(1, 1, "Jaheira", "JAHEIRA")
    local hostDefault = BfBot.Persist.GetDefaultConfig()
    hostDefault.presets[1].spells.SPPR101 = {
        kind = "spl", on = 0, tgt = "s", pri = 1, rep = 1, lock = 0,
    }
    BfBot.Persist._Import(j2, { cfg = hostDefault })
    BfBot.Persist.SyncMpGuestRestore()
    assert(EEex_GetUDAux(j2).BBMpGuestHydrated == 1)

    -- Host hands Jaheira to Guest in Arbitration mid-session
    T_Ctrl[1] = 2
    BfBot.Persist.SyncMpGuestRestore()
    """)
    assert lua.eval("EEex_GetUDAux(T_Party[1]).BBMpGuestHydrated") == 2
    assert lua.eval("BfBot.Persist.GetSpellRepeat(T_Party[1], 1, 'SPPR101')") == 4


@pytest.mark.parametrize("mode", ["singleplayer", "mp_host"])
def test_sp_and_mp_host_never_touch_guest_store(tmp_path: Path, mode: str) -> None:
    lua = build_mp_world(tmp_path)
    if mode == "singleplayer":
        lua.execute("T_Network.m_bConnectionEstablished = 0; T_Network.m_bIsHost = 0")
    else:
        lua.execute("T_Network.m_bConnectionEstablished = 1; T_Network.m_bIsHost = 1")
    lua.execute(r"""
    T_AddMember(0, 0, "HostPC", "")
    local c = T_AddMember(1, 1, "Companion", "COMP")
    BfBot.Persist.SetSpellEnabled(c, 1, "SPWI305", 1, "spl")
    BfBot.Persist.CreatePresetAll("Extra")
    BfBot.Persist.SyncMpGuestRestore()
    BfBot.Exec._SafetyTick()
    """)
    assert lua.eval("BfBot.Mp.IsMpGuest()") is False
    assert lua.eval("BfBot.Mp.IsMpHost()") is (mode == "mp_host")
    assert not (tmp_path / "game/buffbot_mp_guest.lua").exists()
    assert lua.eval("T_IniSection('BuffBot').MpGuestStore") is None


def test_sandboxed_parser_rejects_binary_and_malicious_globals(tmp_path: Path) -> None:
    lua = build_mp_world(tmp_path)
    parsed, reason = lua.eval('BfBot.Persist._ParseMpGuestChunk("\\27Lua")')
    assert parsed is None
    assert reason == "binary chunk rejected"
    lua.execute(r"""
    T_Pwned = nil
    local parsed, err = BfBot.Persist._ParseMpGuestChunk(
        "T_Pwned = 1; BfBot._mpGuest = { v = 1, campaigns = {} }"
    )
    assert(type(parsed) == "table" and err == nil)
    assert(T_Pwned == nil)
    """)


def _load_plan_and_summon(lua: LuaRuntime) -> None:
    lua.execute(r"""
    BfBot._GetDeathVar = function(sprite) return sprite and sprite.m_scriptName or "" end
    BfBot.Exec._IsAlive = function() return true end
    BfBot.Scan._SummonIdentity = function(entry)
        if entry and entry.kind == "clone" then
            return "clone:" .. tostring(entry.ownerName or "?")
        end
        return "summon"
    end
    """)
    for name in ("BfBotPln", "BfBotSum"):
        lua.execute((ROOT / f"buffbot/{name}.lua").read_text(encoding="utf-8"))


@pytest.mark.parametrize("role", ["host", "guest"])
def test_unassigned_character_tab_is_read_only_and_keeps_targets_available(
    tmp_path: Path, role: str
) -> None:
    lua = build_mp_world(tmp_path)
    _load_plan_and_summon(lua)
    if role == "host":
        lua.execute("T_Network.m_bIsHost = 1; T_Network.m_idLocalPlayer = 1")
        remote_slot, local_slot = 1, 0
    else:
        lua.execute("T_Network.m_bIsHost = 0; T_Network.m_idLocalPlayer = 2")
        remote_slot, local_slot = 0, 1

    lua.execute(f"""
    T_Ctrl = {{ [0] = 1, [1] = 2 }}
    local host = T_AddMember(0, 0, "HostPC", "")
    local guest = T_AddMember(1, 1, "GuestMage", "GMAGE")
    for _, s in ipairs({{ host, guest }}) do
        s.m_typeAI = {{ m_Class = 1 }}
    end
    local remoteSprite = T_Party[{remote_slot}]
    local localSprite = T_Party[{local_slot}]
    EEex_GetUDAux(remoteSprite)[BfBot.Persist._KEY] = nil

    BfBot.UI._view = "party"
    BfBot.UI._perspective = "caster"
    buffbot_isOpen = true
    BfBot.UI._charSlot = {remote_slot}
    BfBot.UI._RefreshState()
    """)

    # Remote tab shows empty spell list + localized lock banner, dimmed tab color, and never dirties UDAux
    assert lua.eval("#buffbot_spellTable") == 0
    assert lua.eval("BfBot.UI._currentCasterEditable") is False
    assert lua.eval("BfBot.UI._IsRemoteCasterLocked()") is True
    assert lua.eval("BfBot.UI._SearchFoundNothing()") is False
    assert lua.eval("BfBot.UI._CanEditCurrentCaster()") is False
    assert lua.eval("BfBot.UI._CanCast()") is False
    assert lua.eval(f"BfBot.UI._CharTabColor({remote_slot}) == BfBot.UI._T('btnTextOff')") is True
    assert lua.eval(f"BfBot.UI._CharTabColor({local_slot}) == BfBot.UI._T('btnText')") is True
    assert "another player" in lua.eval(f"BfBot.UI._CharTabTooltip({remote_slot})")
    assert lua.eval(f"BfBot.UI._CharTabTooltip({local_slot})") == ""
    assert lua.eval(f"EEex_GetUDAux(T_Party[{remote_slot}])[BfBot.Persist._KEY] == nil") is True

    # Recipient view keeps all character tab colors normal and tooltips clear
    lua.execute('BfBot.UI._perspective = "recipient"')
    assert lua.eval(f"BfBot.UI._CharTabColor({remote_slot}) == BfBot.UI._T('btnText')") is True
    assert lua.eval(f"BfBot.UI._CharTabTooltip({remote_slot})") == ""
    lua.execute('BfBot.UI._perspective = "caster"')

    # Guarded UI mutation attempts on remote slot refuse cleanly without creating UDAux config
    lua.execute(f"""
    T_Out = {{}}
    buffbot_spellTable = {{ {{ resref = "SPWI305", on = 0, rep = 1, kind = "spl",
        variants = {{ {{ resref = "SPWI305A", name = "VarA" }} }} }} }}
    buffbot_selectedRow = 1
    BfBot.UI.ToggleSpell(1)
    BfBot.UI.StepSelectedRepeat(1)
    BfBot.UI.OpenTargets(1)
    BfBot.UI.OpenSpellPicker()
    BfBot.UI.AddPickedSpell()
    BfBot.UI.ExcludeSelected()
    BfBot.UI.OpenVariants(1)
    BfBot.UI.ToggleLock(1)
    BfBot.UI.ExportConfig()
    BfBot.UI.OpenImportPicker()
    buffbot_importList = {{ {{ name = "x", filename = "x.lua" }} }}
    buffbot_importSelected = 1
    BfBot.UI.ImportSelected()
    assert(EEex_GetUDAux(T_Party[{remote_slot}])[BfBot.Persist._KEY] == nil)
    assert(#T_Out >= 8)
    """)

    # Switching to locally controlled caster keeps ALL party members as selectable targets
    lua.execute(f"""
    BfBot.UI._charSlot = {local_slot}
    BfBot.UI._RefreshState()
    local rowIdx = nil
    for i, r in ipairs(buffbot_spellTable) do
        if r.resref == "SPWI305" then rowIdx = i break end
    end
    assert(rowIdx ~= nil)
    BfBot.UI.OpenTargets(rowIdx)
    """)
    picker_names = list(lua.eval("buffbot_pickerOrder").values())
    assert "HostPC" in picker_names
    assert "GuestMage" in picker_names


def test_mp_open_and_arbitration_auto_select_and_refresh_control(tmp_path: Path) -> None:
    lua = build_mp_world(tmp_path)
    # Host initially lost Slot 0 to Guest in Arbitration; _OnOpen must jump to Slot 1
    lua.execute(r"""
    T_Network.m_bIsHost = 1
    T_Network.m_idLocalPlayer = 1
    T_Ctrl = { [0] = 2, [1] = 1 }
    T_AddMember(0, 0, "HostPC", "")
    T_AddMember(1, 1, "Companion", "COMP")

    BfBot.UI._view = "party"
    BfBot.UI._charSlot = 0
    BfBot.UI._OnOpen()
    assert(BfBot.UI._charSlot == 1)
    assert(BfBot.UI._currentCasterEditable == true)

    -- Mid-session Arbitration hands Slot 1 to Guest and returns Slot 0 to Host
    T_Ctrl[0] = 1
    T_Ctrl[1] = 2
    BfBot.Exec._lastSafetyTick = 0
    BfBot.Exec._SafetyTick()
    assert(BfBot.UI._currentCasterEditable == false)
    assert(BfBot.UI._IsRemoteCasterLocked() == true)
    """)


def test_mp_summons_and_predicted_clones_respect_ownership(tmp_path: Path) -> None:
    lua = build_mp_world(tmp_path)
    _load_plan_and_summon(lua)
    lua.execute(r"""
    T_Network.m_bIsHost = 0
    T_Network.m_idLocalPlayer = 2
    T_Ctrl = { [0] = 1, [1] = 2 }
    local host = T_AddMember(0, 0, "HostPC", "")
    local guest = T_AddMember(1, 1, "GuestMage", "GMAGE")
    host.m_typeAI = { m_Class = 1 }
    guest.m_typeAI = { m_Class = 1 }
    BfBot.Persist.SetSpellEnabled(host, 1, "SPWI703", 1, "spl")
    BfBot.Persist.SetSpellEnabled(guest, 1, "SPWI703", 1, "spl")

    -- Only GuestMage's predicted Project Image appears on Guest (never HostPC's)
    local origCreators = BfBot.Summon.Creators
    BfBot.Summon.Creators = function(row)
        if row and row.resref == "SPWI703" then
            return { { kind = "clone", image = 2, resource = "SPWI703" } }
        end
        return {}
    end
    local predicted = BfBot.Summon.PredictedSummons(1)
    assert(#predicted == 1 and predicted[1].ownerName == "GuestMage")
    BfBot.Summon.Creators = origCreators

    -- Live remote summon: ownerless summon belongs to Host (slot 0); Guest sees it locked
    local remoteSummon = {
        m_id = 500, name = "Planetar", m_nCopyParent = -1,
        m_baseStats = { m_generalState = 0 },
        m_derivedStats = { m_generalState = 0 },
        getName = function(self) return self.name end,
        getActiveStats = function(self) return self.m_derivedStats end,
        getSpellState = function() return false end,
    }
    EEex_GameObject_Get = function(id) return id == 500 and remoteSummon or nil end
    EEex_GameObject_IsSprite = function(o) return o ~= nil end
    EEex_GameObject_CastUserType = function(o) return o end

    local remoteEntry = {
        oid = 500, name = "Planetar", kind = "summon", identity = "planetar",
    }
    BfBot.Scan.GetAlliedSummons = function() return { remoteEntry } end
    local q, reason = BfBot.Persist.BuildQueueForSummon(remoteEntry, 1)
    -- No preset yet → no_summon_preset; once configured, MP rule blocks it
    assert(q == nil and reason == "reason.queue.no_summon_preset")

    local sumPreset = BfBot.Persist.GetSummonPreset("planetar", 1)
    sumPreset.spells.SPPR101 = { on = 1, tgt = "s", pri = 1, rep = 1 }
    local q2, reason2 = BfBot.Persist.BuildQueueForSummon(remoteEntry, 1)
    assert(q2 == nil and reason2 == "reason.queue.not_locally_controlled")

    -- Exec._BuildQueue must use IsSummonLocallyControlled (never IsLocallyControlled on summon)
    local wrongCall = false
    local realIsLocal = BfBot.Mp.IsLocallyControlled
    BfBot.Mp.IsLocallyControlled = function(s)
        if s == remoteSummon then wrongCall = true end
        return realIsLocal(s)
    end
    local execQ, execReason = BfBot.Exec._BuildQueue({
        { casterRef = { kind = "summon", oid = 500, name = "Planetar" },
          spell = "SPPR101", target = "self", durCat = "long", rep = 1 },
    })
    BfBot.Mp.IsLocallyControlled = realIsLocal
    assert(not wrongCall)
    assert(execQ == nil or #execQ == 0)

    -- UI Summons view on remote summon is locked and never seeds/edits preset
    BfBot.UI._view = "summons"
    BfBot.UI._presetIdx = 1
    buffbot_isOpen = true
    BfBot.UI._RefreshSummonList()
    BfBot.UI._RefreshState()
    assert(BfBot.UI._currentCasterEditable == false)
    assert(#buffbot_spellTable == 0)
    assert(BfBot.UI._IsRemoteCasterLocked() == true)
    assert(BfBot.UI._CanCycleQuickCast() == false)
    assert(BfBot.UI._SummonTabColor(1) == BfBot.UI._T("btnTextOff"))
    """)
