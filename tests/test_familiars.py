"""EA 3 companions, including recipients with no book or usable powers (#124).

Run the actual area sweep, panel, save handlers, queue builders and targeting
against a small world with synthetic engine objects and resource metadata.
"""

from pathlib import Path

import pytest
from lupa.luajit21 import LuaRuntime


SOURCE = Path(__file__).resolve().parents[1] / "buffbot"

WORLD = """
local area = { ptr = 1234, m_lVertSort = {} }
objects, stored, scans, log = {}, {}, {}, {}
function text(value) return { get = function() return value end } end
function spawn(id, ea, name, dv, owner)
    local s = {
        m_id = id, m_typeAI = { m_EnemyAlly = ea, m_Class = 1 },
        m_baseStats = { m_generalState = 0 }, m_nCopyParent = -1,
        m_bInCopy = 0, m_lSummonedBy = { m_Instance = owner or -1 },
        m_pArea = area, m_scriptName = text(dv or ""), m_resref = text("CRE" .. id),
        getName = function() return name end, aux = {},
        m_equipment = { m_items = { get = function() end } },
        getCasterLevelForSpell = function() return 4 end,
        GetQuickButtons = function(self, kind)
            scans[self.m_id] = true
            if kind == 4 and self.ready then
                return { { m_abilityId = { m_res = text(self.ready) }, m_count = 3 } }
            end
            return {}
        end,
    }
    objects[id] = s
    table.insert(area.m_lVertSort, id)
    return s
end
function memorize(sprite, resref, ready)
    sprite.m_memorizedSpellsInnate = { getReference = function()
        return { { m_spellId = text(resref) } }
    end }
    sprite.ready = ready and resref or nil
    BfBot.Scan.Invalidate(sprite)
end
function configure(target)
    local cfg = BfBot.Persist.GetDefaultConfig()
    cfg.presets[1].spells.WARD = {
        on = 1, kind = "spl", pri = 1, rep = 1, tgt = target, tgtUnlock = 1,
    }
    hero.aux.BB = cfg
end
function EEex_Sprite_GetInPortrait(i) if i == 0 then return hero end end
function EEex_Sprite_GetPortraitIndex(s) return s == hero and 0 or -1 end
EEex_Sprite_GetCharacterIndex = EEex_Sprite_GetPortraitIndex
function EEex_GameObject_Get(id) return objects[id] end
function EEex_GameObject_IsSprite(s) return s ~= nil end
function EEex_GameObject_CastUserType(s) return s end
function EEex_UDToPtr(userdata) return userdata.ptr end
function EEex_GetUDAux(sprite) return sprite.aux end
function EEex_Utility_IterateCPtrList(list, fn)
    for _, value in ipairs(list) do if fn(value) then break end end
end
function EEex_Utility_FreeCPtrList() end
function EEex_AIBase_SetStoredScriptingTarget(sprite, key, target)
    stored[sprite] = { [key] = target }
end
function EEex_AIBase_GetStoredScriptingTarget(sprite, key) return stored[sprite][key] end
function EEex_Sprite_GetKnownMageSpellsWithAbilityIterator() return function() end end
EEex_Sprite_GetKnownPriestSpellsWithAbilityIterator = EEex_Sprite_GetKnownMageSpellsWithAbilityIterator
EEex_Sprite_GetKnownInnateSpellsWithAbilityIterator = EEex_Sprite_GetKnownMageSpellsWithAbilityIterator
function EEex_Resource_Demand(resref, kind)
    if kind ~= "SPL" then return end
    return { itemType = 4, spellLevel = 1, abilityCount = 1,
        getAbilityForLevel = function() return { quickSlotIcon = text("ICON") } end }
end
EEex_BAnd = bit.band
function Infinity_GetClockTicks() return 100 end
function Infinity_PushMenu() end
function Infinity_PopMenu() end
BfBot.Class.Classify = function(resref)
    return { isBuff = resref == "WARD", defaultTarget = "s" }
end
BfBot.Class.GetDuration = function() return 300 end
BfBot.Class.ScoreOpcodes = function() return 1, {} end
BfBot.Class._DetectVariants = function() end
BfBot.Class.IsRadialParty = function() return false end
BfBot.Exec._LogEntry = function(level, msg) log[#log + 1] = { level, msg } end
hero = spawn(1, 2, "Hero")
cat = spawn(2, 3, "Cat", "FAMCAT")
imp = spawn(3, 3, "Imp", "FAMIMP")
guard = spawn(4, 4, "Guard", "GUARD")
wolf = spawn(5, 4, "Wolf", "WOLF", 1)
memorize(hero, "WARD", true)
memorize(imp, "WARD", true)
memorize(guard, "WARD", true)
configure("s")
"""


@pytest.fixture
def lua():
    runtime = LuaRuntime(unpack_returned_tuples=True)
    runtime.execute("io = nil; Infinity_DisplayString = function() end")
    for module in ("Cor", "Loc", "Cls", "Scn", "Mp", "Exe", "Per", "Pln", "UI"):
        runtime.execute((SOURCE / f"BfBot{module}.lua").read_text(encoding="utf-8"))
    runtime.execute(WORLD)
    return runtime


def test_recipients_need_no_book_and_unlinked_allies_are_never_scanned(lua):
    lua.execute("""
        recipients = BfBot.Scan.GetAlliedSummons(true)
        assert(next(scans) == nil)
        casters = BfBot.Scan.GetAlliedSummons()
        cached = BfBot.Scan.GetAlliedSummons(true)
        assert(BfBot._cache.summonRecipients.list[1].sprite == nil)
        assert(BfBot._cache.summons.list[1].sprite == nil)
    """)
    for key in ("recipients", "cached"):
        assert [r["identity"] for r in lua.eval(key).values()] == ["famcat", "famimp", "wolf"]
    assert lua.eval("#casters") == 1
    assert lua.eval("casters[1].identity") == "famimp"
    assert lua.eval("casters[1].isFamiliar") == 1
    assert lua.eval("scans[4]") is None
    assert lua.eval("BfBot.Scan.ClassifySummonSprite(guard, true)") == (None, "origin")


@pytest.mark.parametrize("ea", [2, 4, 5, 6, 30, 128, 255])
def test_only_familiar_ea_bypasses_the_origin_check(lua, ea):
    lua.execute(f"imp.m_typeAI.m_EnemyAlly = {ea}")
    assert lua.eval("BfBot.Scan.ClassifySummonSprite(imp) == nil")
    assert lua.eval("BfBot.Scan.ClassifySummonSprite(imp, true) == nil")


def test_memorized_only_usable_buff_distinguishes_an_imp_from_a_recipient(lua):
    lua.execute("""
        memorize(cat, "ATTACK", true)
        memorize(imp, "WARD", false)
        assert(BfBot.Scan.ClassifySummonSprite(imp) == nil)
        assert(BfBot.Scan.GetCastableSpells(imp).WARD.count == 0)
        assert(BfBot.Scan.ClassifySummonSprite(imp, true))
        assert(BfBot.Scan.ClassifySummonSprite(cat) == nil)
        memorize(imp, "WARD", true)
        BfBot.UI._view = "summons"
        BfBot.UI._RefreshSummonList()
        BfBot.UI._RefreshSummonsView()
    """)
    assert lua.eval("#BfBot.UI._summonList") == 1
    assert lua.eval("buffbot_spellTable[1].resref") == "WARD"
    assert lua.eval("buffbot_spellTable[1].on") == 0
    assert lua.eval("hero.aux.BB.summons.famcat") is None
    lua.execute("""
        BfBot.UI.ToggleSpell(1)
        queue = BfBot.Persist.BuildQueueFromPreset(1)
        casts = BfBot.Exec._BuildQueue(queue, 0)
    """)
    assert lua.eval("casts.s3[1].targetObj") == "Myself"
    assert lua.eval("casts.s3[1].targetSprite") is None
    assert lua.eval("casts.s3[1].casterRef.identity") == "famimp"


def test_saved_recipient_uses_live_name_on_first_panel_open(lua):
    lua.execute("""
        hero.aux.BB.presets[1].spells.WARD.tgt = "sum:famcat"
        BfBot.UI._RefreshRecipientLabels()
        rows = BfBot.UI._BuildSpellRows(
            hero, hero.aux.BB.presets[1], BfBot.Scan.GetCastableSpells(hero), nil)
    """)
    assert lua.eval("rows[1].targetText") == "Cat"


def test_picker_persistence_and_execution_keep_a_mixed_ordered_list(lua):
    lua.execute("""
        spawn(6, 3, "Another Cat", "FAMCAT")
        buffbot_charNames = { "Hero" }
        buffbot_spellTable = BfBot.UI._BuildSpellRows(
            hero, hero.aux.BB.presets[1], BfBot.Scan.GetCastableSpells(hero), nil)
        BfBot.UI.OpenTargets(1)
        assert(table.concat(buffbot_pickerOrder, ",") == "Hero,sum:famcat,sum:famimp,sum:wolf")
        assert(BfBot.UI._PickerRowName(2) == "Cat")
        BfBot.UI.PickerToggle(1)
        BfBot.UI.PickerToggle(2)
        BfBot.UI.PickerDone()
        save = BfBot.Persist._Export(hero)
        hero.aux = {}
        BfBot.Persist._Import(hero, save)
        queue = BfBot.Persist.BuildQueueForCharacter(0, 1)
        casts = BfBot.Exec._BuildQueue(queue, 0)
        target = casts.p0[2]
    """)
    assert lua.eval("BfBot.Persist._HANDLER") == "BuffBot"
    assert lua.eval("hero.aux.BB.v") == 10
    assert lua.eval("queue[1].target") == 1
    assert lua.eval("queue[2].target") == "sum:famcat"
    assert lua.eval("target.targetSprite") is None
    assert lua.eval("target.targetRef.oid") == 2
    assert lua.eval("BfBot.Exec._PlanCast(target).action") == "ReallyForceSpellRES"
    assert lua.eval("BfBot.Exec._AimAtSummon(hero, target) == cat")
    assert lua.eval("stored[hero][BfBot.Exec.SUMMON_TARGET_KEY] == cat")
    lua.execute("target.d5 = { wrapper = 'D5Z101' }")
    assert "5E" in lua.eval("BfBot.Exec._PlanCast(target).refuse")


@pytest.mark.parametrize("change", [
    "objects[2] = nil",
    "cat.m_baseStats.m_generalState = 0x800",
    "cat.m_typeAI.m_EnemyAlly = 4",
    "cat.m_typeAI.m_EnemyAlly = 255",
    "cat.m_scriptName = text('IMPOSTOR')",
    "cat.m_pArea = { ptr = 99 }",
    "cat.m_pArea = nil",
])
def test_caster_and_recipient_disappearance_rechecked_before_use(lua, change):
    lua.execute("""
        target = BfBot.Exec._ResolveTargets("sum:famcat", hero, 0, false)[1]
        caster = { ref = target.targetRef, name = "Cat" }
        assert(BfBot.Exec._ResolveCasterForStep(caster) == cat)
    """)
    lua.execute(change)
    assert lua.eval("BfBot.Exec._AimAtSummon(hero, target) == nil")
    assert lua.eval("BfBot.Exec._ResolveCasterForStep(caster) == nil")
    assert lua.eval("next(stored) == nil")


def test_packed_away_target_skips_and_respawn_resolves_by_identity(lua):
    lua.execute("""
        configure({ "sum:famcat", "Hero" })
        objects[2] = nil
        skipped = BfBot.Exec._BuildQueue(BfBot.Persist.BuildQueueFromPreset(1), 0)
        assert(#skipped.p0 == 1 and skipped.p0[1].targetObj == "Player1")
        assert(log[1][1] == "INFO")
        spawn(9, 3, "Cat", "FAMCAT")
        back = BfBot.Exec._BuildQueue(BfBot.Persist.BuildQueueFromPreset(1), 0)
    """)
    assert lua.eval("back.p0[1].targetRef.oid") == 9
    assert lua.eval("back.p0[2].targetObj") == "Player1"


@pytest.mark.parametrize("removed", [True, False])
def test_mid_run_missing_or_already_buffed_familiar_advances_without_slot_debit(lua, removed):
    lua.globals().removed = removed
    lua.execute("""
        configure({ "sum:famcat", "Hero" })
        local exec = BfBot.Exec
        local queue = exec._BuildQueue(BfBot.Persist.BuildQueueFromPreset(1), 0).p0
        if removed then objects[2] = nil end
        actions = {}
        EEex_Action_QueueResponseStringOnAIBase = function(action, sprite)
            assert(sprite == hero)
            table.insert(actions, action)
        end
        exec._ActiveEffectRemaining = function(sprite)
            if sprite == cat then return 300 end
        end
        exec._ConsumeSpellSlot = function() error("skipped cast spent a slot") end
        exec._state, exec._castCount, exec._skipCount = "running", 0, 0
        exec._casters = { p0 = { ref = queue[1].casterRef, name = "Hero",
            queue = queue, cheatBoundary = 0 } }
        exec._ProcessCasterEntry("p0", 1)
    """)
    assert lua.eval("BfBot.Exec._skipCount") == 1
    assert lua.eval("BfBot.Exec._castCount") == 1
    assert lua.eval("next(stored) == nil")
    assert lua.eval("actions[1]") == 'SpellRES("WARD",Player1)'
    assert "_Advance" in lua.eval("actions[2]")


def test_scriptless_companion_keeps_its_key_when_the_save_bakes_its_cre(lua):
    lua.execute("""
        cat.m_scriptName = text("NONE")
        before = BfBot.Scan.ClassifySummonSprite(cat, true)
        cat.m_scriptName = text("")
        cat.m_resref = text("*FAMCAT")
        after = BfBot.Scan.ClassifySummonSprite(cat, true)
    """)
    assert lua.eval("before.identity") == lua.eval("after.identity") == "name:cat"


def test_explicit_targets_survive_the_party_plan_without_expanding_all(lua):
    lua.execute("""
        configure("sum:famcat")
        snap = BfBot.Plan.Snapshot()
        requests = BfBot.Plan.ImportLegacy(snap, 1)
        queue, plan = BfBot.Plan.BuildQueue(snap, requests)
        rows = BfBot.Plan.ByGroup(snap, plan)
        recipients = BfBot.Plan.ByRecipient(snap, plan)
        hero.aux.BB.presets[1].spells.WARD.tgt = "p"
        all = BfBot.Plan.ImportLegacy(snap, 1)
    """)
    assert lua.eval("#snap.order") == 1
    assert lua.eval("queue[1].target") == "sum:famcat"
    assert lua.eval("rows[1].planned") == 1
    assert lua.eval("rows[1].recipients[2].name") == "Cat"
    assert lua.eval("rows[1].recipients[2].summonTarget") == "sum:famcat"
    assert lua.eval("recipients[2].key") == "sum:famcat"
    assert lua.eval("#all") == 1
    assert lua.eval("all[1].target") == "protagonist"


def test_unavailable_familiar_chip_removes_only_its_own_target_key(lua):
    lua.execute("""
        configure({ "Hero", "sum:famcat" })
        objects[2] = nil
        BfBot.UI._perspective = "recipient"
        buffbot_partyTable = BfBot.UI._RefreshPartyRows()
        local chip = buffbot_partyTable[1].chips[2]
        assert(chip.summonTarget == "sum:famcat" and chip.state == "problem")
        assert(chip.reason == BfBot.Plan.REASON.RECIPIENT_UNAVAILABLE)
        BfBot.UI._Refresh = function() end
        BfBot.UI.ToggleRecipient(1, 2)
    """)
    assert lua.eval("hero.aux.BB.presets[1].spells.WARD.tgt") == "Hero"
    assert lua.eval("hero.aux.BB.presets[1].spells.WARD.on") == 1


def test_mp_control_change_between_drawing_and_clicking_a_familiar_chip(lua):
    lua.execute("""
        configure("sum:famcat")
        BfBot.UI._perspective = "recipient"
        buffbot_partyTable = BfBot.UI._RefreshPartyRows()
        BfBot.Mp.IsLocallyControlled = function() return false end
        BfBot.UI._DisplayRemoteControlBlocked = function(name) refused = name end
        BfBot.UI.ToggleRecipient(1, 2)
    """)
    assert lua.eval("refused") == "Hero"
    assert lua.eval("hero.aux.BB.presets[1].spells.WARD.on") == 1
    assert lua.eval("hero.aux.BB.presets[1].spells.WARD.tgt") == "sum:famcat"


def test_mp_unassigned_familiar_stays_a_recipient_and_is_read_only(lua):
    lua.execute("""
        BfBot.Mp._IsMpSession = function() return true end
        BfBot.Mp.IsLocallyControlled = function(sprite)
            assert(sprite == hero)
            return false
        end
        BfBot.UI._view = "summons"
        BfBot.UI._RefreshSummonList()
        BfBot.UI._RefreshSummonsView()
        assert(not BfBot.UI._currentCasterEditable)
        assert(next(hero.aux.BB.summons) == nil)
        desc = BfBot.Scan.ClassifySummonSprite(imp)
        hero.aux.BB.summons.famimp = { presets = { {
            spells = { WARD = { on = 1, tgt = "s" } },
        } } }
        queue, why = BfBot.Persist.BuildQueueForSummon(desc, 1)
    """)
    assert lua.eval("queue") is None
    assert lua.eval("why") == "reason.queue.not_locally_controlled"
    assert lua.eval('BfBot.Exec._ResolveTargets("sum:famimp", hero, 0, false)[1].targetRef.oid') == 3


@pytest.mark.parametrize("ability", [0, 2])
def test_only_familiars_can_queue_items_and_clones_never_inherit_them(lua, ability):
    lua.globals().ability = ability
    lua.execute("""
        key = "itm:WAND:" .. ability
        local wand = { m_flags = 1, ptr = 100, pRes = { resref = text("WAND") } }
        cat.m_equipment.m_items.get = function(_, slot) if slot == 18 then return wand end end
        EEex_Resource_Demand = function(resref, kind)
            if kind == "ITM" and resref == "WAND" then
                return { itemType = 35, abilityCount = ability + 1 }
            end
        end
        BfBot.Scan._CanWearItem = function() return true end
        BfBot.Scan._GetItemAbility = function(_, i)
            return { ptr = 200 + i * 56, effectCount = 0, quickSlotIcon = text("ICON") }
        end
        EEex_ReadU8 = function(p) return (p - 200) % 56 == 12 and 1 or 3 end
        EEex_ReadU16 = function() return 3 end
        BfBot.Class.Classify = function(_, _, _, _, resource)
            return { isBuff = resource == key }
        end
        desc = BfBot.Scan.ClassifySummonSprite(cat)
        row = BfBot.Scan.GetCastableSpells(cat)[key]
        assert(row.abilityIdx == ability and row.itemSlot == 18 and row.count == 3)
        preset = BfBot.Persist.GetSummonPreset(desc.identity, 1)
        preset.qc = 2
        preset.spells[key] = { on = 1, tgt = "sum:wolf", pri = 1, rep = 2 }
        save = BfBot.Persist._Export(hero)
        hero.aux = {}
        BfBot.Persist._Import(hero, save)
        queue = BfBot.Persist.BuildQueueForSummon(desc, 1)
        casts = BfBot.Exec._BuildQueue(queue, 2)
        assert(BfBot.Exec._PlanCast(casts.s2[1]).action == "item")
        assert(next(BfBot.Persist._SeedCloneSpells(preset, { [key] = row })) == nil)
        cat.m_typeAI.m_EnemyAlly = 4
        cat.m_lSummonedBy.m_Instance = 1
        assert(next(BfBot.Scan._BuildItemCatalog(cat)) == nil)
        assert(not BfBot.Persist.BuildQueueForSummon(desc, 1))
        cat.m_typeAI.m_EnemyAlly = 3
        cat.m_nCopyParent = 1
        assert(next(BfBot.Scan._BuildItemCatalog(cat)) == nil)
        assert(not BfBot.Persist.BuildQueueForSummon(desc, 1))
    """)
    assert lua.eval("save.cfg.summons.famcat.presets[1].spells[key].kind") is None
    assert lua.eval("queue[1].kind") == "itm"
    assert lua.eval("queue[1].cheat") == 0
    assert lua.eval("queue[1].itemResref") == "WAND"
    assert lua.eval("#casts.s2") == 2
    assert lua.eval("casts.s2[1].abilityIdx") == ability
    assert lua.eval("casts.s2[2].targetRef.identity") == "wolf"
