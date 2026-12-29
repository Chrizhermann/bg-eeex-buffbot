"""Regression tests for spells memorized without a known-spell entry.

Covers CRE-baked innates such as Dusk NPC's Infused Valor (P_SP1D) and
Heroic Defense (P_SP2D), which live in m_memorizedSpellsInnate with zero
entries in m_knownSpellsInnate, as well as quick-button fallback and
exhausted (count = 0) retention.
"""

from pathlib import Path

from lupa.luajit21 import LuaRuntime
import pytest

from bitwise import BITWISE


ROOT = Path(__file__).resolve().parents[1]
CLASS_SOURCE = (ROOT / "buffbot" / "BfBotCls.lua").read_text(encoding="utf-8")
SCAN_SOURCE = (ROOT / "buffbot" / "BfBotScn.lua").read_text(encoding="utf-8")


HARNESS = """
BfBot_Warnings = {}
BfBot = {
    Class = {},
    Scan = {},
    _cache = { class = {}, scan = {} },
    _overrides = {},
    _Log = function() end,
    _Print = function() end,
    _Warn = function(m) table.insert(BfBot_Warnings, m) end,
    _GetName = function(s) return s and s.name or "?" end,
    _fields = {
        fb_count = "effectCount",
        fb_opcode = "opcode",
        fb_param1 = "p1",
        fb_param2 = "p2",
        fb_target = "target",
        fb_res = "res",
        fb_timing = "timing",
        fb_duration = "duration",
        friendly_flags = "flags",
    },
}

T_Spells = {}
T_Strings = {
    [400378] = "Infused Valor",
    [400380] = "Heroic Defense",
    [400382] = "Aura of Fear",
    [400384] = "Last Effort",
    [100101] = "Steel Warrior",
}

function T_Effect(opcode, duration, p1, p2, target, timing, res)
    return {
        opcode = opcode,
        duration = duration or 0,
        p1 = p1 or 0,
        p2 = p2 or 0,
        target = target or 2,
        timing = timing or 0,
        res = res and { get = function() return res end } or nil,
    }
end

function T_Spell(resref, opts)
    opts = opts or {}
    local effects = opts.effects or {}
    local ability = {
        actionType = opts.actionType or 5,
        flags = opts.flags or 0,
        missileType = opts.missileType or 1,
        effectCount = #effects,
        effects = effects,
        quickSlotIcon = { get = function() return opts.icon or (resref .. "B") end },
    }
    local header = {
        genericName = opts.nameRef or 0,
        identifiedName = 0xFFFFFFFF,
        itemType = opts.spellType or 4,
        spellLevel = opts.level or 1,
        secondaryType = opts.secondaryType or 0,
        abilityCount = 1,
        ability = ability,
        getAbility = function(self, idx)
            if idx == 0 then return self.ability end
            return nil
        end,
        getAbilityForLevel = function(self)
            return self.ability
        end,
    }
    T_Spells[resref:upper()] = header
    return header
end

EEex_Resource_Demand = function(resref, kind)
    if kind ~= "SPL" or type(resref) ~= "string" then return nil end
    return T_Spells[resref:upper()]
end
Infinity_FetchString = function(ref) return T_Strings[ref] or "" end
EEex_Sprite_GetPortraitIndex = function() return -1 end
EEex_Utility_IterateCPtrList = function(list, fn)
    for _, v in ipairs(list) do
        if fn(v) then return end
    end
end
EEex_Utility_FreeCPtrList = function() end

local function knownIterator(field)
    return function(sprite)
        local i = 0
        return function()
            i = i + 1
            local resref = sprite[field][i]
            if resref == nil then return nil end
            return 0, i - 1, resref, nil
        end
    end
end
EEex_Sprite_GetKnownMageSpellsWithAbilityIterator = knownIterator("knownMage")
EEex_Sprite_GetKnownPriestSpellsWithAbilityIterator = knownIterator("knownPriest")
EEex_Sprite_GetKnownInnateSpellsWithAbilityIterator = knownIterator("knownInnate")

local function makeMemBook(byLevel)
    return {
        getReference = function(_, level)
            local raw = byLevel[level]
            if not raw then return {} end
            local out = {}
            for _, entry in ipairs(raw) do
                local resref = type(entry) == "table" and entry.res or entry
                local flags = type(entry) == "table" and (entry.flags or 1) or 1
                out[#out + 1] = {
                    m_spellId = { get = function() return resref end },
                    m_flags = flags,
                }
            end
            return out
        end,
    }
end

function T_Sprite(opts)
    opts = opts or {}
    local sprite = {
        m_id = opts.id or 701,
        name = opts.name or "Dusk",
        knownMage = opts.knownMage or {},
        knownPriest = opts.knownPriest or {},
        knownInnate = opts.knownInnate or {},
        buttons = opts.buttons or {},
    }
    if opts.memMage ~= nil then
        sprite.m_memorizedSpellsMage = makeMemBook(opts.memMage)
    end
    if opts.memPriest ~= nil then
        sprite.m_memorizedSpellsPriest = makeMemBook(opts.memPriest)
    end
    if opts.memInnate ~= nil then
        sprite.m_memorizedSpellsInnate = makeMemBook(opts.memInnate)
    end
    function sprite:getCasterLevelForSpell() return opts.casterLevel or 12 end
    function sprite:GetQuickButtons(btnType)
        local list = {}
        for resref, count in pairs(self.buttons[btnType] or {}) do
            list[#list + 1] = {
                m_abilityId = { m_res = { get = function() return resref end } },
                m_count = count,
            }
        end
        return list
    end
    return sprite
end
"""


@pytest.fixture
def lua_env() -> LuaRuntime:
    runtime = LuaRuntime(unpack_returned_tuples=True)
    runtime.execute("jit.off()")
    runtime.execute(HARNESS)
    runtime.execute(BITWISE)
    runtime.execute(CLASS_SOURCE)
    runtime.execute(SCAN_SOURCE)
    runtime.execute(
        "BfBot.Class._GetFeatureBlock = function(_, ability, idx) return ability.effects[idx + 1] end"
    )
    return runtime


def test_dusk_memorized_only_innates_discovered_and_classified_as_buffs(
    lua_env: LuaRuntime,
) -> None:
    facts = lua_env.execute(
        """
        -- Mirrors RamosPabloA/NPC_Dusk_MOD p_sp1d.spl (Infused Valor),
        -- p_sp2d.spl (Heroic Defense), and P_spinG.spl (Steel Warrior).
        T_Spell("P_SP1D", {
            nameRef = 400378, level = 1, spellType = 4, secondaryType = 13,
            actionType = 4, icon = "P_SP1DB",
            effects = {
                T_Effect(101, 600, 0, 24),
                T_Effect(101, 600, 0, 106),
                T_Effect(101, 600, 0, 23),
                T_Effect(142, 600, 0, 37),
            },
        })
        T_Spell("P_SP2D", {
            nameRef = 400380, level = 1, spellType = 4, secondaryType = 7,
            actionType = 1, icon = "P_SP2DB",
            effects = {
                T_Effect(30, 600, 10, 0),
                T_Effect(29, 600, 10, 0),
                T_Effect(28, 600, 10, 0),
                T_Effect(27, 600, 10, 0),
                T_Effect(31, 600, 10, 0),
                T_Effect(86, 600, 10, 0),
                T_Effect(87, 600, 10, 0),
                T_Effect(88, 600, 10, 0),
                T_Effect(89, 600, 10, 0),
                T_Effect(206, 600, 0, 0, 2, 0, "P_SP2DB"),
            },
        })
        T_Spell("P_SPING", {
            nameRef = 100101, level = 5, spellType = 4, secondaryType = 1,
            actionType = 5, icon = "P_SPINGB",
            effects = { T_Effect(218, 900, 6, 0, 1) },
        })

        -- Dusk knows Steel Warrior (via AddSpecialAbility), while Infused Valor
        -- and Heroic Defense live ONLY in m_memorizedSpellsInnate (CRE-baked).
        local dusk = T_Sprite({
            knownInnate = { "P_SPING" },
            memInnate = {
                [0] = { "P_SP1D", "P_SP1D", "P_SP1D", "P_SP2D", "P_SP2D", "P_SP2D", "P_SPING" },
            },
            buttons = { [4] = { P_SP1D = 3, P_SP2D = 3, P_SPING = 1 } },
        })

        local spells, total = BfBot.Scan.GetCastableSpells(dusk)
        local valor = spells.P_SP1D
        local defense = spells.P_SP2D
        local steel = spells.P_SPING
        return {
            total = total,
            warnings = #BfBot_Warnings,
            valorName = valor and valor.name or "",
            valorCount = valor and valor.count or -1,
            valorBuff = valor and valor.class and valor.class.isBuff or false,
            valorAoE = valor and valor.isAoE or -1,
            valorDur = valor and valor.duration or -1,
            defName = defense and defense.name or "",
            defCount = defense and defense.count or -1,
            defBuff = defense and defense.class and defense.class.isBuff or false,
            defSelfOnly = defense and defense.isSelfOnly or -1,
            defDur = defense and defense.duration or -1,
            steelCount = steel and steel.count or -1,
        }
        """
    )

    assert facts["warnings"] == 0
    assert facts["total"] == 3
    assert facts["valorName"] == "Infused Valor"
    assert facts["valorCount"] == 3
    assert facts["valorBuff"] is True
    assert facts["valorAoE"] == 1
    assert facts["valorDur"] == 600
    assert facts["defName"] == "Heroic Defense"
    assert facts["defCount"] == 3
    assert facts["defBuff"] is True
    assert facts["defSelfOnly"] == 0
    assert facts["defDur"] == 600
    assert facts["steelCount"] == 1


def test_exhausted_memorized_only_innate_stays_in_catalog_with_zero_count(
    lua_env: LuaRuntime,
) -> None:
    facts = lua_env.execute(
        """
        T_Spell("P_SP2D", {
            nameRef = 400380, level = 1, spellType = 4, secondaryType = 7,
            actionType = 1, effects = { T_Effect(86, 600, 10, 0) },
        })
        -- All 3 uses spent: m_flags=0 in memorized list, absent from GetQuickButtons.
        local dusk = T_Sprite({
            memInnate = {
                [0] = {
                    { res = "P_SP2D", flags = 0 },
                    { res = "P_SP2D", flags = 0 },
                    { res = "P_SP2D", flags = 0 },
                },
            },
            buttons = { [4] = {} },
        })
        local spells, total = BfBot.Scan.GetCastableSpells(dusk)
        local row = spells.P_SP2D
        return {
            total = total,
            present = row ~= nil,
            count = row and row.count or -1,
            name = row and row.name or "",
        }
        """
    )

    assert facts["total"] == 1
    assert facts["present"] is True
    assert facts["count"] == 0
    assert facts["name"] == "Heroic Defense"


def test_quick_button_fallback_discovers_castable_spl_and_skips_bfbt_or_missing(
    lua_env: LuaRuntime,
) -> None:
    facts = lua_env.execute(
        """
        T_Spell("P_SP2D", {
            nameRef = 400380, level = 1, spellType = 4, secondaryType = 7,
            actionType = 1, effects = { T_Effect(86, 600, 10, 0) },
        })
        T_Spell("BFBT01", {
            nameRef = 400380, level = 1, spellType = 4,
            actionType = 5, effects = { T_Effect(86, 600, 10, 0) },
        })
        -- Sprite exposes no m_memorizedSpells* arrays; only GetQuickButtons reports P_SP2D.
        local sprite = T_Sprite({
            buttons = { [4] = { P_SP2D = 2, BFBT01 = 1, NOTASPL = 1 } },
        })
        local spells, total = BfBot.Scan.GetCastableSpells(sprite)
        return {
            total = total,
            hasDef = spells.P_SP2D ~= nil,
            defCount = spells.P_SP2D and spells.P_SP2D.count or -1,
            hasBfbt = spells.BFBT01 ~= nil,
            hasMissing = spells.NOTASPL ~= nil,
        }
        """
    )

    assert facts["total"] == 1
    assert facts["hasDef"] is True
    assert facts["defCount"] == 2
    assert facts["hasBfbt"] is False
    assert facts["hasMissing"] is False


def test_mixed_case_deduplication_across_known_memorized_and_quick_buttons(
    lua_env: LuaRuntime,
) -> None:
    facts = lua_env.execute(
        """
        T_Spell("P_SP1D", {
            nameRef = 400378, level = 1, spellType = 4,
            actionType = 4, effects = { T_Effect(101, 600, 0, 24) },
        })
        T_Spell("SPPR101", {
            nameRef = 100101, level = 1, spellType = 2,
            actionType = 4, effects = { T_Effect(130, 36, 0, 0) },
        })
        local sprite = T_Sprite({
            knownInnate = { "p_sp1d" },
            memInnate = { [0] = { "P_SP1D" } },
            memPriest = { [0] = { "SPPR101" } },
            buttons = { [2] = { sppr101 = 2 }, [4] = { P_SP1D = 3 } },
        })
        local spells, total = BfBot.Scan.GetCastableSpells(sprite)
        return {
            total = total,
            innateCount = spells.p_sp1d and spells.p_sp1d.count or -1,
            noUpperDup = spells.P_SP1D == nil,
            priestCount = spells.SPPR101 and spells.SPPR101.count or -1,
        }
        """
    )

    assert facts["total"] == 2
    assert facts["innateCount"] == 3
    assert facts["noUpperDup"] is True
    assert facts["priestCount"] == 2
