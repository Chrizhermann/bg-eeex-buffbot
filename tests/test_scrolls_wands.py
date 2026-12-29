"""#123. Exercise the live inventory layout, classifier and action boundary together."""

from pathlib import Path

import pytest

from test_item_child_buffs import runtime as graph
from test_item_swap import _runtime as inventory


ROOT = Path(__file__).resolve().parents[1]


def runtime():
    lua = inventory()
    lua.execute((ROOT / "buffbot/BfBotCls.lua").read_text(encoding="utf-8"))
    lua.execute(
        """
        BfBot._fields = {fb_opcode="op", fb_count="effectCount", fb_target="target",
            fb_param1="p1", fb_param2="p2", fb_timing="timing", fb_duration="duration",
            fb_res="res", friendly_flags="flags", fb_start="startingEffect"}
        local load = EEex_Resource_Load2DA
        EEex_Resource_Load2DA = function(r)
            if r == "ITEM_USE" then return {findRowLabel=function() return -1 end} end
            return load(r)
        end
        function power(h, idx, op, target, p1, p2)
            local ptr = h.ptr + h.abilityOffset + 56*idx
            local a = pointers[ptr]
            a.actionType, a.flags, a.effectCount = target or 1, 0, 1
            bytes[ptr+12] = a.actionType
            a.effect = {op=op, p1=p1 or 1, p2=p2 or 0, target=2, timing=0, duration=60}
            return a
        end
        BfBot.Class._GetFeatureBlock = function(_, a) return a.effect end
        S, C, E = BfBot.Scan, BfBot.Class, BfBot.Exec
        h = defineItem("SCROLL",11)
        cast = power(h,0,30)
        scribe = power(h,1,147)
        w = defineItem("WAND",35)
        power(w,0,12,4)
        power(w,1,30)
        function catalog() return S._BuildItemCatalog(sprite) end
        caster = {ref={kind="party", slot=0}, advanceToken=27}
        E._state, E._casters, E._castCount = "running", {p0=caster}, 0
        function queue(row, target, recipient)
            local e = {itemResref=row.itemResref, itemType=row.itemType, abilityIdx=row.abilityIdx,
                targetObj=target or "Myself", spellName="Test", targetName="Target",
                casterName="Wearer"}
            return E._QueueItem("p0",caster,e,row,sprite,"advance",recipient)
        end
        """
    )
    return lua


@pytest.mark.parametrize("slot", [15, 16, 17, 18, 30, 33])
@pytest.mark.parametrize("stack", [1, 4])
def test_scroll_does_not_even_read_write_magic(slot, stack):
    lua = runtime()
    lua.globals().slot, lua.globals().stack = slot, stack
    assert lua.execute(
        """
        local item = placeItem(slot,"SCROLL")
        words[item.ptr+0x1C] = stack
        words[cast.ptr+0x22] = 0 -- a modded max must not erase the stack
        local original, touched = EEex_PtrToUD, 0
        EEex_PtrToUD = function(ptr,...)
            if ptr==scribe.ptr then touched=touched+1; error("Write Magic read") end
            return original(ptr,...)
        end
        C.SetOverride("itm:SCROLL:1",true)
        local rows=catalog()
        local r=assert(rows.SCROLL,table.concat(warnings))
        assert(r.abilityIdx==0 and r.itemMultiAbility==0 and r.count==stack)
        assert(r.class.isBuff and not rows["itm:SCROLL:1"])
        assert(S._GetItemAbility(h,1)==nil)
        assert(C.Classify("SCROLL",h,scribe,"itm","itm:SCROLL:1",1)==nil)
        assert(C.Classify("SCROLL",h,scribe,"itm","SCROLL",0)==nil)
        assert(queue(r))
        assert(actions[1]=="UseItemSlotAbility(Myself,"..slot..",0)")
        assert(actions[2]=="SmallWait(2)" and actions[3]:find("_AfterItemUse"))
        assert(BfBot.Persist.GetItemSwap(sprite)==nil)
        r.abilityIdx=1
        assert(not queue(r) and #actions==3)
        return touched
        """
    ) == 0


@pytest.mark.parametrize("category, index", [(11, 0), (35, 0), (35, 1)])
def test_learn_spell_never_reaches_scoring_manual_add_or_a_stale_queue(category, index):
    lua = runtime()
    lua.globals().category, lua.globals().index = category, index
    lua.execute(
        """
        local r=category==11 and "SCROLL" or "WAND"
        local key=S._ItemKey(r,index)
        placeItem(18,r)
        C.SetOverride(key,true)
        local row=assert(catalog()[key])
        local a=power(headers[r],index,147)
        assert(C.Classify(r,headers[r],a,"itm",key,index)==nil)
        local original, seen=C.Classify, false
        C.Classify=function(res,header,ability,...)
            if ability==a then seen=true end
            return original(res,header,ability,...)
        end
        assert(not catalog()[key] and not seen)
        assert(not queue(row) and #actions==0)
        """
    )


@pytest.mark.parametrize("wrapper", [146, 148])
def test_nested_learn_spell_at_a_higher_child_level_is_never_overridable(wrapper):
    lua = graph()
    lua.globals().wrapper = wrapper
    assert lua.execute(
        """
        header("INNER",{ability({effect(30)}),ability({effect(147)},1,12)})
        header("OUTER",{ability({effect(146,"INNER")})})
        local root=header("WAND",{ability({effect(wrapper,"OUTER")})})
        root.itemType=35
        BfBot.Class.SetOverride("WAND",true)
        return BfBot.Class.Classify("WAND",root,root:getAbility(0),"itm","WAND",0)==nil
        """
    )


@pytest.mark.parametrize("slot", [15, 18, 33])
@pytest.mark.parametrize("charges", [1, 7])
def test_mixed_wand_has_separate_counts_overrides_and_native_targeted_actions(slot, charges):
    lua = runtime()
    lua.globals().slot, lua.globals().charges = slot, charges
    lua.execute(
        """
        local item=placeItem(slot,"WAND")
        words[item.ptr+0x1C],words[item.ptr+0x1E]=13,charges
        local rows=catalog()
        local r=assert(rows["itm:WAND:1"])
        assert(r.class.isBuff and r.count==charges and r.abilityIdx==1)
        assert(not rows.WAND.class.isBuff and rows.WAND.count==13)
        C.SetOverride("WAND",true)
        assert(catalog().WAND.class.isBuff)
        C.SetOverride("itm:WAND:1",false)
        assert(not catalog()["itm:WAND:1"].class.isBuff)
        assert(queue(r,'EEex_Target("BfBotTarget")'))
        assert(actions[1]=='UseItemSlotAbility(EEex_Target("BfBotTarget"),'..slot..',1)')
        local other=placeItem(slot,"SCROLL")
        assert(not queue(r))
        slots[slot]=item
        item.m_flags=0
        assert(not queue(r) and not catalog().WAND)
        item.m_flags=1
        dwords[w.ptr+0x1E]=0x800
        assert(not queue(r) and #actions==3)
        assert(BfBot.Persist.GetItemSwap(sprite)==nil)
        """
    )


def test_quick_slot_first_then_backpack_and_no_debit_from_stale_callbacks():
    runtime().execute(
        """
        local quick=placeItem(17,"SCROLL")
        local pack=placeItem(18,"SCROLL")
        placeItem(19,"SCROLL",0)
        local r=catalog().SCROLL
        assert(r.count==4 and r.itemSlot==17)
        words[quick.ptr+0x1C]=0
        r=catalog().SCROLL
        assert(r.count==2 and r.itemSlot==18 and queue(r))
        E._AfterItemUse("p0",26)
        E._state="stopped"
        E._AfterItemUse("p0",27)
        assert(#actions==3)
        E._state="running"
        E._AfterItemUse("p0",27)
        assert(#actions==5 and actions[4]=="SmallWait(6)" and actions[5]:find("_Advance"))
        E._AfterItemUse("p0",27)
        assert(#actions==5)
        """
    )


@pytest.mark.parametrize("target", ["Myself", "Player3", 'EEex_Target("BfBotTarget")'])
def test_point_power_uses_the_live_target_position(target):
    lua = runtime()
    lua.globals().target = target
    assert lua.execute(
        """
        placeItem(18,"WAND")
        power(w,1,127,4,48,1)
        local row=catalog()["itm:WAND:1"]
        assert(row.itemPoint and row.class.isBuff)
        sprite.m_pos={x=101,y=202}
        local recipient={m_pos={x=303,y=404}}
        assert(queue(row,target,target~="Myself" and recipient or nil))
        return actions[1]
        """
    ) == f"UseItemPointSlot([{('101.202' if target == 'Myself' else '303.404')}],18,1)"


@pytest.mark.parametrize(
    "restriction",
    [
        "dwords[h.ptr+0x1E]=0x800",        # fighter
        "dwords[h.ptr+0x1E]=0x08000000",   # human
        "dwords[h.ptr+0x1E]=0x10",         # lawful
        "dwords[h.ptr+0x1E]=0x04",         # good
        "stats[152]=0x80;kitRows={{0x80,0x80}};bytes[h.ptr+0x2F]=0x80",  # conjurer
        "stats[152]=0x4321;kitRows={{0x4321,0x10000000}};bytes[h.ptr+0x29]=16",
    ],
)
def test_header_restrictions_and_use_any_item(restriction):
    lua = runtime()
    lua.execute(restriction)
    lua.execute(
        """
        placeItem(17,"SCROLL")
        assert(not catalog().SCROLL)
        stats[302]=1
        assert(not catalog().SCROLL)
        stats[191]=1
        assert(catalog().SCROLL)
        bytes[h.ptr+0x2A]=19
        assert(not catalog().SCROLL)
        """
    )


@pytest.mark.parametrize("mode,cls,allowed", [(0, 2, False), (0, 1, True), (1, 2, True), (1, 1, False)])
def test_op319_is_applied_even_with_uai(mode, cls, allowed):
    lua = runtime()
    lua.globals().mode, lua.globals().cls = mode, cls
    assert lua.execute(
        """
        stats[191]=1
        placeItem(18,"WAND")
        words[w.ptr+0x70]=1
        local fx=w.ptr+w.effectsOffset
        words[fx],bytes[fx+3],dwords[fx+4],dwords[fx+8]=319,mode,cls,5
        return catalog().WAND~=nil
        """
    ) == allowed


@pytest.mark.parametrize("mode,level,allowed", [(2, 9, True), (2, 10, False), (3, 10, True), (3, 9, False)])
def test_op319_stat_based_splprot_modes(mode, level, allowed):
    lua = runtime()
    lua.globals().mode, lua.globals().level = mode, level
    assert lua.execute(
        """
        local load=EEex_Resource_Load2DA
        EEex_Resource_Load2DA=function(name)
            if name~="SPLPROT" then return load(name) end
            return {
                getDimensions=function() return 3,1 end,
                getAtPoint=function(_,x,y) assert(y==0);return ({34,-1,4})[x+1] end,
            }
        end
        stats[34]=level
        placeItem(18,"SCROLL")
        words[h.ptr+0x70]=1
        local fx=h.ptr+h.effectsOffset
        words[fx],bytes[fx+3],dwords[fx+4],dwords[fx+8]=319,mode,10,0
        return catalog().SCROLL~=nil
        """
    ) == allowed


@pytest.mark.parametrize(
    "op,value,mode",
    [(12, 6, 524288), (166, -10, 0), (166, 0xFFFFFFF6, 0), (127, 24, 8),
     (33, -4, 0), (44, 5, 1), (6, 3, 1), (22, -2, 0), (221, 0, 0), (230, 0, 0)],
)
def test_harmful_power_with_a_positive_marker_stays_manual(op, value, mode):
    lua = graph()
    lua.globals().op, lua.globals().value, lua.globals().mode = op, value, mode
    lua.execute(
        """
        header("CHILD",{ability({effect(30),effect(142),effect(op,nil,0,60,value,mode)})})
        local root=header("WAND",{ability({effect(148,"CHILD")},4)})
        root.itemType=35
        local function buff()
            return BfBot.Class.Classify("WAND",root,root:getAbility(0),"itm","WAND",0).isBuff
        end
        assert(not buff())
        BfBot.Class.SetOverride("WAND",true)
        assert(buff())
        """
    )
