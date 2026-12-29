-- ============================================================
-- BfBotCls.lua — Buff Classifier (BfBot.Class)
-- Opcode-based scoring, MSECTYPE, duration, AoE detection,
-- manual override, and main classification function.
-- ============================================================

BfBot.Class = {}

-- ============================================================
-- Opcode Score Tables
-- Source: docs/spell-system-and-buff-classification.md §2.3
-- Verified against IESDP BG(2)EE opcode reference.
-- Opcodes not in any table score 0 (neutral).
-- ============================================================

BfBot.Class._OPCODE_SCORES = {}

-- Helper to populate score table from an array of opcodes
local function _addOpcodes(tbl, opcodes, score)
    for _, op in ipairs(opcodes) do
        tbl[op] = score
    end
end

-- Strong buff opcodes: +2 each
_addOpcodes(BfBot.Class._OPCODE_SCORES, {
    -- Stat modifiers
    0,   -- AC vs. Damage Type
    1,   -- Attacks Per Round
    6,   -- Charisma
    10,  -- Constitution
    15,  -- Dexterity
    19,  -- Intelligence
    22,  -- Luck (cumulative)
    44,  -- Strength
    49,  -- Wisdom
    54,  -- THAC0
    167, -- THAC0 (Missiles)
    233, -- Proficiency
    278, -- To Hit
    284, -- Melee THAC0
    285, -- Melee Damage
    286, -- Missile Damage
    301, -- Critical Hit
    305, -- THAC0 (Off-Hand)
    306, -- THAC0 (On-Hand)
    325, -- Save vs. All
    345, -- Enchantment Bonus
    346, -- Save vs. School

    -- Resistances
    27,  -- Acid Resistance
    28,  -- Cold Resistance
    29,  -- Electricity Resistance
    30,  -- Fire Resistance
    31,  -- Magic Damage Resistance
    84,  -- Magical Fire Resistance
    85,  -- Magical Cold Resistance
    86,  -- Slashing Resistance
    87,  -- Crushing Resistance
    88,  -- Piercing Resistance
    89,  -- Missiles Resistance

    -- Saving throws
    33,  -- Save vs. Death
    34,  -- Save vs. Wands
    35,  -- Save vs. Petrification/Polymorph
    36,  -- Save vs. Breath
    37,  -- Save vs. Spells

    -- Buff states and protections
    16,  -- Haste
    18,  -- Maximum HP
    20,  -- Invisibility
    65,  -- Blur
    69,  -- Non-Detection
    83,  -- Protection from Projectile
    98,  -- Regeneration
    100, -- Protection from Creature Type
    101, -- Protection from Opcode
    102, -- Protection from Spell Levels
    119, -- Mirror Image
    120, -- Protection from Melee Weapons
    129, -- Aid (state)
    130, -- Bless (state)
    131, -- Positive Chant (state)
    132, -- Raise STR/CON/DEX Non-Cumulative
    133, -- Luck Non-Cumulative
    153, -- Sanctuary
    155, -- Minor Globe of Invulnerability
    156, -- Protection from Normal Missiles
    163, -- Free Action
    166, -- Magic Resistance
    218, -- Stoneskin
    282, -- Set Spell State (SPLSTATE)
    314, -- Golem Stoneskin
    317, -- Haste 2
    328, -- Set Extended/Spell State
    335, -- Seven Eyes

    -- Spell protection and bounce
    197, -- Bounce (by Projectile)
    198, -- Bounce (by Opcode)
    199, -- Bounce (by Power Level)
    200, -- Bounce (by Power Level, decrementing)
    201, -- Immunity (by Power Level, decrementing)
    202, -- Bounce (by School)
    203, -- Bounce (by Secondary Type)
    204, -- Protection (by School)
    205, -- Protection (by Secondary Type)
    206, -- Protection from Spell
    207, -- Bounce (by Resource)
    212, -- Freedom
    223, -- Immunity (by School, decrementing)
    226, -- Immunity (by Secondary Type, decrementing)
    227, -- Bounce (by School, decrementing)
    228, -- Bounce (by Secondary Type, decrementing)
    259, -- Spell Trap (by Power Level)
    292, -- Backstab Protection
    299, -- Chaos Shield
    302, -- Can Use Any Item
    310, -- Protection from Timestop
    318, -- Protection from Resource
    324, -- Immunity to Resource and Message

    -- Skill modifiers
    21,  -- Lore
    59,  -- Stealth
    90,  -- Open Locks
    91,  -- Find Traps
    92,  -- Pick Pockets
    190, -- Attack Speed
    191, -- Casting Level
    262, -- Visual Range
    275, -- Hide in Shadows
    276, -- Detect Illusion
    277, -- Set Traps
}, 2)

-- Weak buff opcodes: +1 each
_addOpcodes(BfBot.Class._OPCODE_SCORES, {
    17,  -- Current HP (Healing)
    42,  -- Wizard Spell Slots
    62,  -- Priest Spell Slots
    63,  -- Infravision
    111, -- Create Magical Weapon
    171, -- Give Ability
    188, -- Aura Cleansing
    189, -- Casting Time Modifier
    250, -- Damage Modifier
    261, -- Restore Lost Spells
}, 1)

-- Strong offensive opcodes: -3 each
_addOpcodes(BfBot.Class._OPCODE_SCORES, {
    5,   -- Charm
    12,  -- Damage
    13,  -- Instant Death
    24,  -- Horror (Panic)
    25,  -- Poison
    38,  -- Silence
    39,  -- Sleep
    40,  -- Slow
    45,  -- Stun
    55,  -- Kill Creature Type
    74,  -- Blindness
    76,  -- Feeblemindedness
    78,  -- Disease
    80,  -- Deafness
    109, -- Hold
    128, -- Confusion
    134, -- Petrification
    157, -- Web
    175, -- Hold (II)
    185, -- Hold (II, variant)
    209, -- Kill 60HP
    210, -- Stun 90HP
    211, -- Imprisonment
    213, -- Maze
    216, -- Level Drain
    217, -- Unconsciousness 20HP
    238, -- Disintegrate
    241, -- Control Creature
    264, -- Drop Weapons in Panic
    333, -- Static Charge
}, -3)

-- Summoning opcodes: -2 each
_addOpcodes(BfBot.Class._OPCODE_SCORES, {
    67,  -- Summon Creature
    151, -- Replace Creature
    331, -- Random Monster Summoning
}, -2)

-- MSECTYPE score table
-- Source: docs/spell-system-and-buff-classification.md §2.6
BfBot.Class._MSECTYPE_SCORES = {
    [0]  = 0,  -- None
    [1]  = 2,  -- Spell Protections
    [2]  = 2,  -- Specific Protections
    [3]  = 2,  -- Illusionary Protections
    [4]  = -1, -- Magic Attack
    [5]  = -1, -- Divination Attack
    [6]  = 0,  -- Conjuration
    [7]  = 2,  -- Combat Protections
    [8]  = 0,  -- Contingency
    [9]  = 0,  -- Battleground
    [10] = -3, -- Offensive Damage
    [11] = -3, -- Disabling
    [12] = 0,  -- Combination
    [13] = 0,  -- Non-Combat
}

-- Neutral opcodes (visual, sound, infrastructure) — used by
-- _IsGameplayOpcode to filter what counts for duration calc.
-- These don't affect scoring either (they're not in _OPCODE_SCORES).
BfBot.Class._NEUTRAL_OPCODES = {}
_addOpcodes(BfBot.Class._NEUTRAL_OPCODES, {
    -- Color and glow effects
    7, 8, 9, 41, 50, 51, 52, 53, 61, 66,
    -- Casting graphics, animations
    114, 138, 140, 141, 184, 215,
    -- Text display, sound effects
    139, 174, 327, 330,
    -- Portrait icon management
    142, 169, 240,
    -- Avatar/animation effects
    271, 287, 291, 296, 315, 336, 339, 342,
    -- Effect removal / self-cleanup
    321, 337, 220, 221, 229, 230, 266,
    -- Script/variable management
    82, 99, 103, 107, 187, 265, 309,
    -- Spell casting infrastructure
    146, 147, 148, 177, 182, 183, 232, 234, 272, 283,
}, true)

-- ============================================================
-- Internal Helpers
-- ============================================================

--- Access a feature block by index using pointer arithmetic.
--- Confirmed pattern from architecture-proposal.md R1 resolution.
function BfBot.Class._GetFeatureBlock(header, ability, index)
    local startIdx = ability[BfBot._fields.fb_start]
    local ptr = EEex_UDToPtr(header)
        + header.effectsOffset
        + Item_effect_st.sizeof * (startIdx + index)
    return EEex_PtrToUD(ptr, "Item_effect_st")
end

--- Iterate all feature blocks for an ability.
--- fn(fb, index) is called for each block. Return true from fn to stop early.
--- Wraps iteration in pcall to handle bad pointers gracefully.
function BfBot.Class._IterateFeatureBlocks(header, ability, fn)
    local countField = BfBot._fields.fb_count
    local count = ability[countField]
    if not count or count <= 0 then return end

    local complete = true
    for i = 0, count - 1 do
        local ok, fb = pcall(BfBot.Class._GetFeatureBlock, header, ability, i)
        if ok and fb then
            local stop = fn(fb, i)
            if stop then return end
        else
            complete = false
            BfBot._Warn("Feature block access failed at index " .. i
                .. ": " .. tostring(fb))
        end
    end
    return complete
end

-- Extract the sub-spell resref from an op=146 feature block. The resource
-- field may be a userdata (ResRef) or a plain string depending on the EEex
-- binding; handle both. Returns nil for empty / unusable values.
local function _subSpellRef(fb)
    local v = fb[BfBot._fields.fb_res]
    if v == nil then return nil end
    if type(v) == "userdata" then
        local ok, s = pcall(function() return v:get() end)
        if ok and type(s) == "string" and s ~= "" then return s end
        return nil
    end
    if type(v) == "string" and v ~= "" then return v end
    return nil
end

--- Structurally identify Project Image without relying on a localized name or
--- a particular resref. Opcode 236 parameter 2 selects the image type:
--- 1=Mislead, 2=Project Image, 3=Simulacrum. Wrapper spells may deliver the
--- opcode through op=146, so follow children to the same depth used by the
--- duration classifier (two links), with a resref cycle guard.
function BfBot.Class._IsProjectImage(resref, header, ability)
    -- Classify() is also used by isolated tooling/tests that replace the
    -- scoring seams without bootstrapping Core's EEex field map. In that
    -- reduced environment there is no structural data to inspect.
    if type(BfBot._fields) ~= "table" or not header or not ability then
        return false
    end

    local visited = {}
    if type(resref) == "string" and resref ~= "" then
        visited[resref:upper()] = 0
    end

    local function scan(currentHeader, currentAbility, depth)
        local found = false
        BfBot.Class._IterateFeatureBlocks(
            currentHeader, currentAbility, function(fb, _)
                local opcode = fb[BfBot._fields.fb_opcode]
                if opcode == 236
                    and fb[BfBot._fields.fb_param2] == 2 then
                    found = true
                    return true
                end

                if opcode == 146 and depth < 2 then
                    local childResref = _subSpellRef(fb)
                    local childKey = childResref and childResref:upper() or nil
                    local childDepth = depth + 1
                    local seenDepth = childKey and visited[childKey] or nil
                    -- A resource first reached near the depth limit may still
                    -- expose a valid path when another branch reaches it more
                    -- directly. Revisit only when the new path is shallower;
                    -- equal/deeper paths are cycles or redundant work.
                    if childKey and (seenDepth == nil
                        or childDepth < seenDepth) then
                        visited[childKey] = childDepth
                        local okHeader, childHeader = pcall(
                            EEex_Resource_Demand, childResref, "SPL")
                        if okHeader and childHeader then
                            local okAbility, childAbility = pcall(function()
                                return childHeader:getAbility(0)
                            end)
                            if okAbility and childAbility
                                and scan(childHeader, childAbility, childDepth) then
                                found = true
                                return true
                            end
                        end
                    end
                end
            end)
        return found
    end

    return scan(header, ability, 0)
end

--- Check if an opcode is gameplay-affecting (not visual/infrastructure).
--- Used to filter which effects contribute to duration calculation.
function BfBot.Class._IsGameplayOpcode(opcode)
    return not BfBot.Class._NEUTRAL_OPCODES[opcode]
end

-- ============================================================
-- Scoring Functions
-- ============================================================

--- Step 1: Compute targeting score from ability flags and target type.
--- Returns score contribution and friendly flag value.
function BfBot.Class.ScoreTargeting(ability)
    local score = 0
    local friendlyFlag = false

    -- Check friendly flag: bit 10 of ability.type
    local flagsField = BfBot._fields.friendly_flags
    local flagsVal = ability[flagsField]
    if flagsVal and type(flagsVal) == "number" then
        friendlyFlag = BfBot._BAnd(flagsVal, 0x0400) ~= 0
        if friendlyFlag then
            score = score + 5
        end
    end

    -- Check target type
    local targetType = ability.actionType
    if targetType then
        if targetType == 5 or targetType == 7 then
            -- Self-only target: buff signal
            score = score + 3
        elseif targetType == 3 then
            -- Dead actor target: resurrection, not a buff
            score = score - 5
        end
        -- targetType 1 (living) and 4 (area) add 0
    end

    return score, friendlyFlag
end

--- Step 2: Compute MSECTYPE score from SPL header secondary type.
function BfBot.Class.ScoreMSECTYPE(header)
    local msectype = header.secondaryType
    if not msectype then return 0 end
    return BfBot.Class._MSECTYPE_SCORES[msectype] or 0
end

--- Step 3: Scan all feature blocks and compute opcode score.
--- Also extracts SPLSTATE IDs, self-replace flag, AoE signals,
--- and whether any substantive buff opcode contributed.
--- "Soft" opcodes (17=Healing, 171=Give Ability) score normally
--- but don't count as substantive evidence of a buff.
--- Self-referencing opcodes 318/324 (anti-stacking / toggle
--- infrastructure) are discounted to 0 instead of +2.
function BfBot.Class.ScoreOpcodes(header, ability, resref)
    local score = 0
    local splstates = {}
    local selfReplace = false
    local isToggle = false
    local fbAoE = false
    local hasSubstantive = false

    -- Soft opcodes: positive score but not substantive buff effects
    local SOFT_OPCODES = {[17] = true, [171] = true}

    local resrefUpper = resref and resref:upper() or nil

    BfBot.Class._IterateFeatureBlocks(header, ability, function(fb, _)
        local opcode = fb[BfBot._fields.fb_opcode]
        if not opcode then return end

        -- Check for self-referencing protection/immunity opcodes
        local isSelfRef = false
        if (opcode == 318 or opcode == 324) and resrefUpper then
            local ok, resVal = pcall(function()
                return fb[BfBot._fields.fb_res]:get()
            end)
            if ok and resVal and resVal:upper() == resrefUpper then
                isSelfRef = true
                -- opcode 318 self-ref = toggle mechanism (like stances)
                if opcode == 318 then
                    isToggle = true
                end
            end
        end

        -- Opcode scoring (skip self-referencing 318/324)
        local opScore = BfBot.Class._OPCODE_SCORES[opcode]
        if opScore then
            if isSelfRef then
                -- Don't add score for self-referencing protection/immunity
                -- (SCS anti-stacking or mod toggle infrastructure)
            else
                score = score + opScore
                -- Track substantive buff opcodes (positive, non-soft)
                if opScore > 0 and not SOFT_OPCODES[opcode] then
                    hasSubstantive = true
                end
            end
        end

        -- Extract SPLSTATE IDs from opcodes 282 and 328
        if opcode == 282 or opcode == 328 then
            local stateID = fb[BfBot._fields.fb_param2]
            if stateID and stateID > 0 then
                table.insert(splstates, stateID)
            end
        end

        -- Detect self-replace: opcode 321 (Remove Effects by Resource)
        -- targeting the spell's own resref
        if opcode == 321 and resrefUpper then
            local ok, resVal = pcall(function()
                return fb[BfBot._fields.fb_res]:get()
            end)
            if ok and resVal and resVal:upper() == resrefUpper then
                selfReplace = true
            end
        end

        -- AoE signal from feature block target type
        local fbTarget = fb[BfBot._fields.fb_target]
        if fbTarget then
            -- 4 = everyone, 6 = caster's group
            if fbTarget == 4 or fbTarget == 6 then
                fbAoE = true
            end
        end
    end)

    return score, {
        splstates = splstates,
        selfReplace = selfReplace,
        isToggle = isToggle,
        fbAoE = fbAoE,
        hasSubstantive = hasSubstantive,
    }
end

-- ============================================================
-- Item Child-Spell Analysis
-- ============================================================

-- Item powers can cast at a creature (146) or a point (148).
-- Adapted from Zach Hopkins' BuffBot Redux (MIT). Targeting remains authoritative
-- on the item ability: a child does not change who may activate the power.
-- Breadth-first traversal visits each SPL once at its shortest depth, so
-- duplicate/case-varied links cannot inflate a buff's score. Two links match
-- the existing duration/active-effect analysis. Anything beyond that, missing
-- resources, or recursive delivery stays available for manual inclusion.
-- An item child spell can have a harmless low-level header and a selection
-- menu at a higher caster level. Classification is cached across casters, so
-- inspect every child level for this unattended-casting restriction.
-- The second result forbids Learn Spell even with a cached verdict or a
-- manual override. Unreadable powers cannot safely be used unattended.
function BfBot.Class._ItemOpensChoice(header, ability)
    local pending = {{header = header, ability = ability}}
    local seen, resourceCount, choice = {}, 0, false
    local index = 1
    while index <= #pending do
        local node = pending[index]
        index = index + 1
        local blocked = false
        local complete = BfBot.Class._IterateFeatureBlocks(node.header, node.ability, function(fb)
            local opcode = fb[BfBot._fields.fb_opcode]
            if opcode == 147 then blocked = true; return true end
            if opcode == 214 then choice = true end
            if opcode ~= 146 and opcode ~= 148 then return end
            local res = _subSpellRef(fb)
            local key = res and res:upper()
            if not key or seen[key] then return end
            if resourceCount >= 32 then blocked = true; return true end
            seen[key] = true
            resourceCount = resourceCount + 1
            local ok, childHeader = pcall(EEex_Resource_Demand, res, "SPL")
            if not ok or not childHeader then return end
            if (childHeader.castingEffectCount or 0) > 0 then
                pending[#pending + 1] = {header = childHeader, ability = {
                    [BfBot._fields.fb_start] = childHeader.castingStartingEffect,
                    [BfBot._fields.fb_count] = childHeader.castingEffectCount,
                }}
            end
            local count = tonumber(childHeader.abilityCount) or 1
            if count > 256 then blocked = true; return true end
            for n = 0, count - 1 do
                local loaded, childAbility = pcall(function()
                    return childHeader:getAbility(n)
                end)
                if not loaded or not childAbility then blocked = true; return true end
                pending[#pending + 1] = {header = childHeader, ability = childAbility}
            end
        end)
        if blocked or complete == false then return choice, true end
    end
    return choice, false
end

-- A numerical bonus opcode can just as easily be a curse. The engine
-- exposes negative modifiers as either signed or unsigned dwords.
local _abilityScore = { [6]=true, [10]=true, [15]=true, [19]=true, [44]=true, [49]=true }
local function _harmfulItemEffect(op, amount, mode)
    local penalty = amount < 0 or amount >= 0x80000000
    if _abilityScore[op] then
        return (mode == 0 and penalty) or (mode == 1 and amount < 9)
            or (mode == 2 and amount < 100)
    end
    if op == 22 or (op >= 33 and op <= 37) or op == 166 then
        return mode == 0 and penalty
    end
    return (BfBot.Class._OPCODE_SCORES[op] or 0) == -3
        or op == 221 or op == 230 or (op == 127 and mode >= 5)
end

function BfBot.Class._ScoreItemOpcodes(header, ability, resref, choice)
    if choice == nil then choice = BfBot.Class._ItemOpensChoice(header, ability) end
    local consumable = header.itemType == 11 or header.itemType == 35
    local queue = { { header = header, ability = ability, resref = resref,
        depth = 0, path = {} } }
    local seen, edges = {}, {}
    local score = 0
    local extras = { splstates = {}, selfReplace = false, isToggle = false,
        fbAoE = false, hasSubstantive = false, analysisIncomplete = false,
        requiresSelection = choice }
    local index = 1
    while index <= #queue do
        local node = queue[index]
        index = index + 1
        local ownScore, own = BfBot.Class.ScoreOpcodes(
            node.header, node.ability, node.resref)
        score = score + ownScore
        -- Child states provide classification evidence, but must not become
        -- item-wide fast-negative markers: they may apply to other targets
        -- or belong to only one branch. Keep legacy root markers unchanged;
        -- the existing leaf/source checks handle wrapper active-buff skips.
        if node.depth == 0 then extras.splstates = own.splstates end
        extras.selfReplace = extras.selfReplace or own.selfReplace
        extras.isToggle = extras.isToggle or own.isToggle
        extras.hasSubstantive = extras.hasSubstantive or own.hasSubstantive
        if node.depth == 0 then extras.fbAoE = own.fbAoE end

        BfBot.Class._IterateFeatureBlocks(node.header, node.ability, function(fb)
            local op = fb[BfBot._fields.fb_opcode]
            if op == 214 then extras.requiresSelection = true end
            if consumable then
                local amount, mode = fb[BfBot._fields.fb_param1] or 0, fb[BfBot._fields.fb_param2] or 0
                -- Friendly Monster Summoning tables. Hostile tables start at 5.
                if op == 127 and mode >= 0 and mode <= 4 then
                    score, extras.hasSubstantive = score + 3, true
                end
                -- A protection marker, forced weapon (Polymorph Other), or
                -- negative MR modifier (Pierce Magic) is not a safe buff.
                if _harmfulItemEffect(op, amount, mode)
                    or (op == 111 and ability.actionType == 1 and fb[BfBot._fields.fb_target] == 2) then
                    extras.offensive = true
                end
            end
            if op ~= 146 and op ~= 148 then return end
            local child = _subSpellRef(fb)
            local key = child and child:upper()
            if node.depth > 0 and key then
                local parent = node.resref:upper()
                edges[parent] = edges[parent] or {}
                edges[parent][key] = true
            end
            local timing = BfBot._BAnd(fb[BfBot._fields.fb_timing] or 0, 0xFF)
            if not key or node.path[key]
                or (timing ~= 0 and timing ~= 1 and timing ~= 9) then
                extras.analysisIncomplete = true
                return
            end
            if seen[key] then return end
            if node.depth >= 2 or #queue >= 32 then
                extras.analysisIncomplete = true
                return
            end
            seen[key] = true
            local ok, childHeader, childAbility = pcall(function()
                local h = EEex_Resource_Demand(child, "SPL")
                return h, h and h:getAbility(0)
            end)
            if not ok or not childHeader or not childAbility then
                extras.analysisIncomplete = true
                return
            end
            local path = {}
            for ancestor in pairs(node.path) do path[ancestor] = true end
            path[key] = true
            queue[#queue + 1] = { header = childHeader, ability = childAbility,
                resref = child, depth = node.depth + 1, path = path }
        end)
    end
    -- Shortest-path de-duplication can hide a cycle whose nodes were reached
    -- independently from the root (A -> B and B -> A). Check the graph too.
    local visiting, finished = {}, {}
    local function cyclic(key)
        if visiting[key] then return true end
        if finished[key] then return false end
        visiting[key] = true
        for child in pairs(edges[key] or {}) do
            if cyclic(child) then return true end
        end
        visiting[key], finished[key] = nil, true
        return false
    end
    for key in pairs(edges) do
        if cyclic(key) then extras.analysisIncomplete = true; break end
    end
    return score, extras
end

-- ============================================================
-- Variant Detection (Opcode 214 — Select Spell)
-- ============================================================

--- Detect opcode 214 ("Select Spell") in feature blocks and parse the
--- referenced 2DA to discover variant sub-spells. Returns nil if no
--- opcode 214 found, or an array of {label, resref, name, icon} entries.
function BfBot.Class._DetectVariants(header, ability)
    local op214Res = nil

    BfBot.Class._IterateFeatureBlocks(header, ability, function(fb, _)
        local opcode = fb[BfBot._fields.fb_opcode]
        if opcode == 214 then
            local ok, res = pcall(function() return fb[BfBot._fields.fb_res]:get() end)
            if ok and res and res ~= "" then
                op214Res = res
                return true  -- stop iteration
            end
        end
    end)

    if not op214Res then return nil end

    -- Load the 2DA
    local ok2da, tda = pcall(EEex_Resource_Load2DA, op214Res)
    if not ok2da or not tda then
        BfBot._Warn("Variant 2DA not found: " .. op214Res)
        return nil
    end

    local variants = {}
    local ok, err = pcall(function()
        local _, rows = tda:getDimensions()
        for y = 0, rows - 1 do
            local varResref = tda:getAtPoint(0, y)  -- column 0 = ResRef
            local label = tda:getRowLabel(y)         -- row label (e.g., "ProFire")
            if varResref and varResref ~= "" and varResref ~= "*" then
                -- Load sub-spell SPL for name and icon
                local name = varResref
                local icon = ""
                local targeting = nil
                local splOk, splHeader = pcall(EEex_Resource_Demand, varResref, "SPL")
                if splOk and splHeader then
                    -- Name: try genericName first (SR puts real name there)
                    local n = nil
                    local gn = splHeader.genericName
                    if gn and gn ~= 0 and gn ~= -1 and gn ~= 0xFFFFFFFF and gn ~= 9999999 then
                        local fetchOk, fetched = pcall(Infinity_FetchString, gn)
                        if fetchOk and fetched and fetched ~= "" then n = fetched end
                    end
                    if not n then
                        local idn = splHeader.identifiedName
                        if idn and idn ~= 0 and idn ~= -1 and idn ~= 0xFFFFFFFF and idn ~= 9999999 then
                            local fetchOk2, fetched2 = pcall(Infinity_FetchString, idn)
                            if fetchOk2 and fetched2 and fetched2 ~= "" then n = fetched2 end
                        end
                    end
                    if n then name = n end

                    -- Icon from first ability
                    local abil = splHeader:getAbility(0)
                    if abil then
                        local iconOk, abilIcon = pcall(function() return abil.quickSlotIcon:get() end)
                        if iconOk and abilIcon and abilIcon ~= "" then icon = abilIcon end
                    end

                    -- Targeting of the VARIANT, not of the op-214 wrapper:
                    -- execution casts this resref directly at the resolved
                    -- target, so the picker must follow these flags (#82).
                    local tOk, resolved = pcall(
                        BfBot.Class.GetResourceTargeting, splHeader)
                    if tOk then targeting = resolved end
                end

                table.insert(variants, {
                    label = label,
                    resref = varResref,
                    name = name,
                    icon = icon,
                    -- nil when the variant SPL could not be read: callers
                    -- then keep the parent's verdict rather than guessing.
                    isSelfOnly = targeting and targeting.isSelfOnly or nil,
                    isAoE = targeting and targeting.isAoE or nil,
                    defaultTarget = targeting and targeting.defaultTarget or nil,
                })
            end
        end
    end)

    if not ok then
        BfBot._Warn("Error parsing variant 2DA " .. op214Res .. ": " .. tostring(err))
        return nil
    end

    if #variants == 0 then return nil end
    return variants
end

-- ============================================================
-- Duration
-- ============================================================

--- Compute effective duration from feature blocks.
--- Returns duration in seconds (-1 for permanent), type string, and the
--- list of op=146 sub-spell resrefs encountered during recursion (leaf
--- resrefs). The list is EMPTY for direct-effect spells — GetDuration has
--- no top-level resref of its own; callers wanting a self-fallback apply
--- `or {resref}` themselves.
--- Recurses through op=146 (Cast Spell) into the sub-spell so that
--- hierarchical spells (e.g. Prayer, Chaos of Battle, SR Barkskin)
--- report the timed durations that live in their children.
--- Depth-limited (max 2) and cycle-guarded to stay bounded.
function BfBot.Class.GetDuration(header, ability, _depth, _visited, _leafs, casterLevel)
    _depth = _depth or 0
    _visited = _visited or {}
    _leafs = _leafs or {}  -- collected op=146 sub-spell leaf resrefs

    local maxDuration = 0
    local hasPermanent = false

    BfBot.Class._IterateFeatureBlocks(header, ability, function(fb, _)
        local opcode = fb[BfBot._fields.fb_opcode]
        if not opcode then return end

        -- Hierarchical delivery: op=146 "Cast Spell" chains a sub-spell
        -- whose feature blocks carry the real timed effects. Recurse.
        if (opcode == 146 or opcode == 148) and _depth < 2 then
            local subRes = _subSpellRef(fb)
            if not subRes then return end
            local childLevel = fb[BfBot._fields.fb_param1]
            if not childLevel or childLevel <= 0 then
                childLevel = type(casterLevel) == "function"
                    and casterLevel(subRes) or casterLevel
            end
            local key = subRes and subRes:upper()
            -- A shared child may be cast at different fixed levels, or first
            -- reached on a longer path. Neither should hide a later duration.
            local visitKey = key and (key .. ":" .. tostring(childLevel or 0))
            local seenDepth = visitKey and _visited[visitKey]
            if key and (seenDepth == nil or _depth < seenDepth) then
                _visited[visitKey] = _depth
                local recorded = false
                for _, leaf in ipairs(_leafs) do
                    if leaf:upper() == key then recorded = true; break end
                end
                if not recorded then table.insert(_leafs, subRes) end
                local rOk, subHdr = pcall(EEex_Resource_Demand, subRes, "SPL")
                if rOk and subHdr then
                    local subAbility
                    local aOk = pcall(function()
                        if childLevel and subHdr.getAbilityForLevel then
                            subAbility = subHdr:getAbilityForLevel(childLevel)
                        end
                        subAbility = subAbility or subHdr:getAbility(0)
                    end)
                    if aOk and subAbility then
                        local subDur, subType = BfBot.Class.GetDuration(
                            subHdr, subAbility, _depth + 1, _visited, _leafs, childLevel)
                        if subDur and subDur > 0 then
                            if subDur > maxDuration then maxDuration = subDur end
                        elseif subType == "permanent" then
                            hasPermanent = true
                        end
                    end
                end
            end
            return
        end

        if not BfBot.Class._IsGameplayOpcode(opcode) then return end

        local rawTiming = fb[BfBot._fields.fb_timing]
        if not rawTiming then return end
        -- EEex reads durationType as a word/dword; actual timing mode
        -- is the low byte only (IESDP: 1 byte at offset 0x000C)
        local timing = BfBot._BAnd(rawTiming, 0xFF)

        if timing == 1 or timing == 4 or timing == 9 then
            -- Permanent (until dispelled, or absolute permanent)
            hasPermanent = true
        elseif timing == 0 or timing == 3 then
            -- Timed: use duration field (seconds)
            local dur = fb[BfBot._fields.fb_duration]
            if dur and dur > maxDuration then
                maxDuration = dur
            end
        end
    end)

    -- Prefer timed duration over permanent: if real gameplay effects have
    -- timed durations, those represent the actual buff length. Only return
    -- "permanent" if ALL gameplay effects are permanent (no timed effects).
    -- Fixes spells like Vocalize where a minor permanent side effect (Cure
    -- Intoxication) coexists with the real timed effect (Immunity to Silence).
    if maxDuration > 0 then
        return maxDuration, "timed", _leafs
    end
    if hasPermanent then
        return -1, "permanent", _leafs
    end
    return 0, "timed", _leafs
end

--- Categorize a duration into "long", "short", "instant", or "permanent".
function BfBot.Class.GetDurationCategory(durationSeconds)
    local threshold = 300 -- 5 turns = 300 seconds (configurable via INI later)
    if durationSeconds == -1 then return "permanent" end
    if durationSeconds == 0 then return "instant" end
    if durationSeconds >= threshold then return "long" end
    return "short"
end

-- ============================================================
-- AoE and Targeting
-- ============================================================

--- Determine if a spell is AoE (party-wide) or single-target.
--- For BuffBot: AoE = "cast once, covers party". Self-only = "cast once on self" (not AoE).
--- Only trusts ability header target types; feature block signals (fbAoE) and
--- actionCount==0 are unreliable with SCS (false positives on single-target spells).
function BfBot.Class.IsAoE(ability, fbAoE)
    local targetType = ability.actionType
    -- Self-only spells are never AoE for buff purposes
    if targetType == 5 or targetType == 7 then return false end
    -- Party-wide target types = AoE (4 = everyone, 3 = everyone except caster)
    if targetType == 4 or targetType == 3 then return true end
    return false
end

--- Determine if a spell is self-only (cannot target others).
--- Target type 5 = caster, 7 = caster (instant/default).
function BfBot.Class.IsSelfOnly(ability)
    local targetType = ability.actionType
    return (targetType == 5 or targetType == 7)
end

--- Is this a radial party cast — a SELF-only ability whose projectile covers
--- an area around the caster, so one cast reaches the whole party? Chant,
--- Protection from Evil 10' and the other "10-foot radius" prayers are these:
--- the ability's target type says caster, but the delivery is party-wide.
---
--- Read from PROJECTL.IDS → the PRO file: an area projectile (file type 3)
--- with a non-zero radius and both area flags set. Cached per projectile
--- index, because a party's spellbooks name the same handful of projectiles
--- hundreds of times and each miss costs a resource load.
---
--- The shared plan model uses this to keep a radial cast ONE party request
--- instead of one request per recipient. It deliberately does not change
--- `isSelfOnly` / `isAoE`, which the per-caster view's targeting depends on.
function BfBot.Class.IsRadialParty(ability)
    if not BfBot.Class.IsSelfOnly(ability) then return false end
    local missile = ability.missileType
    if type(missile) ~= "number" or missile <= 1 then return false end
    local C = BfBot.Class
    C._radialProjectiles = C._radialProjectiles or {}
    if C._radialProjectiles[missile] ~= nil then return C._radialProjectiles[missile] end
    local ok, party = pcall(function()
        C._projectileIDs = C._projectileIDs or EEex_Resource_LoadIDS("PROJECTL", true)
        -- missileType is 1-based over an IDS that starts at 0.
        local name = C._projectileIDs:getLine(missile - 1)
        local resource = type(name) == "string" and name:match("(%S+)$")
        local pro = resource and EEex_Resource_Demand(resource, "PRO")
        if not pro or pro.m_wFileType ~= 3 then return false end
        -- EEex's typed PRO header starts after the eight-byte file signature,
        -- so these are the area-extension flags and radius at 0x1F0/0x1F4.
        local ptr = EEex_UDToPtr(pro)
        local flags = EEex_ReadU16(ptr + 0x1F8)
        local radius = EEex_ReadU16(ptr + 0x1FC)
        return radius > 0 and BfBot._BAnd(flags, 0xC0) == 0xC0
    end)
    C._radialProjectiles[missile] = ok and party == true
    return C._radialProjectiles[missile]
end

--- Determine the smart default target for a spell.
function BfBot.Class.GetDefaultTarget(ability, isAoE)
    local targetType = ability.actionType
    -- Self-only spells
    if targetType == 5 or targetType == 7 then return "s" end
    -- AoE spells default to party
    if isAoE then return "p" end
    -- Single-target: default to self (user can override to party or specific member)
    return "s"
end

--- Targeting flags of a CONCRETE spell resource, derived from every ability
--- it declares. An opcode-214 parent is only the engine's self-cast selection
--- wrapper (its ability is practically always target type 5/7), while the
--- chosen variant is cast DIRECTLY at the resolved target
--- (`ReallyForceSpellRES` in BfBotExe) — so the variant's own abilities
--- decide which targets are legal, not the parent's.
--- Self-only is asserted only when NO ability can reach another creature:
--- per-caster-level abilities normally share one target type, and a resource
--- with even one creature-targeting ability must not be locked to Self.
-- @param header SPL header (Spell_Header_st) or nil
-- @return { isSelfOnly = 0|1, isAoE = 0|1, defaultTarget = "s"|"p" } or nil
--         when no ability could be read (caller keeps its own verdict)
function BfBot.Class.GetResourceTargeting(header)
    if not header then return nil end
    local selfOnly, aoe, seen = true, false, false

    local function visit(ability)
        if not ability then return end
        local ok = pcall(function()
            if not BfBot.Class.IsSelfOnly(ability) then selfOnly = false end
            if BfBot.Class.IsAoE(ability, false) then aoe = true end
        end)
        if ok then seen = true end
    end

    local count = tonumber(header.abilityCount) or 0
    for index = 0, count - 1 do
        local ok, ability = pcall(function() return header:getAbility(index) end)
        if ok then visit(ability) end
    end
    if not seen then
        -- abilityCount unreadable/zero: fall back to the first ability, the
        -- same shape the rest of the mod uses for hidden sub-spells.
        local ok, ability = pcall(function() return header:getAbility(0) end)
        if ok then visit(ability) end
    end
    if not seen then return nil end

    if selfOnly then aoe = false end
    return {
        isSelfOnly = selfOnly and 1 or 0,
        isAoE = aoe and 1 or 0,
        defaultTarget = (selfOnly and "s") or (aoe and "p") or "s",
    }
end

--- PURE: the variant record for `resref` in a scan entry's variant array,
--- or nil. Resrefs are compared case-insensitively (2DA spelling and stored
--- config spelling differ freely).
function BfBot.Class.FindVariant(variants, resref)
    if type(variants) ~= "table" or type(resref) ~= "string"
        or resref == "" then
        return nil
    end
    local wanted = resref:upper()
    for _, variant in ipairs(variants) do
        if type(variant) == "table" and type(variant.resref) == "string"
            and variant.resref:upper() == wanted then
            return variant
        end
    end
    return nil
end

-- ============================================================
-- Override Management
-- ============================================================

--- Check if a spell has a user override classification.
function BfBot.Class.GetOverride(resref)
    return BfBot._overrides[resref]
end

--- Set a user override classification for a spell.
function BfBot.Class.SetOverride(resref, value)
    BfBot._overrides[resref] = value
    -- SPL and ITM resources may legally share a resref while exposing
    -- unrelated abilities. Overrides apply to the mixed catalog identity,
    -- so invalidate both source-specific classifier cache entries.
    BfBot._cache.class[resref] = nil
    BfBot._cache.class["itm:" .. resref] = nil
end

-- ============================================================
-- Main Classification Function
-- ============================================================

--- Full classification of a spell or item ability. Returns a ClassResult table.
--- SPL results retain the legacy bare-resref cache key; ITM callers pass
--- sourceKind="itm" so a same-resref SPL can never supply the item verdict.
function BfBot.Class.Classify(resref, header, ability, sourceKind, catalogKey, abilityIdx)
    local choice
    if sourceKind == "itm" then
        if header.itemType == 11 and (abilityIdx ~= 0 or (catalogKey and catalogKey ~= resref
                and catalogKey ~= "itm:" .. resref .. ":0")
                or EEex_UDToPtr(ability) ~= EEex_UDToPtr(header) + header.abilityOffset) then
            return nil
        end
        local blocked
        choice, blocked = BfBot.Class._ItemOpensChoice(header, ability)
        if blocked then return nil end
    end
    -- An item's powers have independent classifications and overrides. Keep
    -- the actual resource for effect analysis (self references, wrappers).
    local identity = catalogKey or resref
    local cacheKey = sourceKind == "itm" and ("itm:" .. identity) or identity
    -- Unlike the resref-level scoring metadata below, Project Image identity
    -- belongs to the currently selected ability header. Compute it on every
    -- call so a multi-ability resource cannot inherit another ability's flag.
    local currentIsProjectImage = BfBot.Class._IsProjectImage(
        resref, header, ability)

    -- Check cache
    local cached = BfBot._cache.class[cacheKey]
    if cached then
        if cached.isProjectImage == currentIsProjectImage then
            return cached
        end
        -- Preserve the invariant cached classification while returning a
        -- per-call scalar overlay. Never mutate the shared cache: callers
        -- holding an earlier ability's result must keep its original flag.
        local overlay = {}
        for k, v in pairs(cached) do overlay[k] = v end
        overlay.isProjectImage = currentIsProjectImage
        return overlay
    end

    local result = {}
    result.msectype = header.secondaryType or 0
    result.isProjectImage = currentIsProjectImage

    -- Leaf sub-spell resrefs from the op=146 chain (empty table for
    -- direct-effect spells). Pre-flight already-active checks need this:
    -- wrapper spells/items deliver their real effects via the leaf SPL,
    -- so the leaf resref — not the parent — is what appears on the
    -- target's effect list. Computed ONCE and set here, where `result`
    -- is built, so BOTH return sites below (the override early-return
    -- and the normal return) hand out a table that carries the field.
    local _, _, leafResrefs = BfBot.Class.GetDuration(header, ability)
    result.leafResrefs = leafResrefs

    -- Check user override
    local override = BfBot.Class.GetOverride(identity)
    if override ~= nil then
        result.isBuff = override
        result.isAmbiguous = false
        result.overridden = true
        result.score = override and 10 or -10
        result.targetScore = 0
        result.msecScore = 0
        result.opcodeScore = 0
        result.selfReplacePenalty = 0
        result.splstates = {}
        result.selfReplace = false
        result.hasSubstantive = true
        result.noSubstance = false
        result.friendlyFlag = false
        if sourceKind == "itm" then
            result.requiresSelection = choice
        end

        -- Duration computed per-sprite in scan entry, not here (classification is resref-level)
        result.isAoE = BfBot.Class.IsAoE(ability, false)
        result.isSelfOnly = BfBot.Class.IsSelfOnly(ability)
        result.defaultTarget = BfBot.Class.GetDefaultTarget(ability, result.isAoE)

        -- Detect opcode 214 variants even for overridden spells
        local ovrVariants = BfBot.Class._DetectVariants(header, ability)
        if ovrVariants and #ovrVariants > 0 then
            result.hasVariants = true
            result.variants = ovrVariants
        else
            result.hasVariants = false
            result.variants = nil
        end

        BfBot._cache.class[cacheKey] = result
        return result
    end

    result.overridden = false
    result.noSubstance = false

    -- Step 1: Targeting score
    result.targetScore, result.friendlyFlag = BfBot.Class.ScoreTargeting(ability)

    -- Step 2: MSECTYPE score
    result.msecScore = BfBot.Class.ScoreMSECTYPE(header)

    -- Step 3: Opcode score + extract metadata
    local opcodeExtras
    local scoreOpcodes = sourceKind == "itm"
        and BfBot.Class._ScoreItemOpcodes or BfBot.Class.ScoreOpcodes
    result.opcodeScore, opcodeExtras = scoreOpcodes(header, ability, resref, choice)
    result.splstates = opcodeExtras.splstates
    result.selfReplace = opcodeExtras.selfReplace
    result.isToggle = opcodeExtras.isToggle
    result.hasSubstantive = opcodeExtras.hasSubstantive
    result.analysisIncomplete = opcodeExtras.analysisIncomplete or false
    result.requiresSelection = opcodeExtras.requiresSelection or false

    -- Toggle penalty: opcode 318 self-ref = stance/toggle, not prebuff
    -- (opcode 321 self-ref = normal buff refresh, no penalty)
    result.selfReplacePenalty = result.isToggle and -8 or 0

    -- Total score
    result.score = result.targetScore + result.msecScore
        + result.opcodeScore + result.selfReplacePenalty

    -- Step 4: Threshold
    if result.score >= 3 then
        result.isBuff = true
        result.isAmbiguous = false
    elseif result.score <= -3 then
        result.isBuff = false
        result.isAmbiguous = false
    else
        -- Ambiguous: lean buff if score >= 0
        result.isAmbiguous = true
        result.isBuff = (result.score >= 0)
    end

    -- Step 5: Substance check
    -- If score passed threshold but no substantive buff opcode
    -- contributed, the score came entirely from targeting/MSECTYPE/
    -- infrastructure. Not a real buff.
    if result.isBuff and not result.hasSubstantive then
        result.isBuff = false
        result.isAmbiguous = true
        result.noSubstance = true
    end

    -- Duration computed per-sprite in scan entry, not here (classification is resref-level)

    -- AoE
    result.isAoE = BfBot.Class.IsAoE(ability, opcodeExtras.fbAoE)

    -- Self-only
    result.isSelfOnly = BfBot.Class.IsSelfOnly(ability)

    -- Default target
    result.defaultTarget = BfBot.Class.GetDefaultTarget(ability, result.isAoE)

    -- Detect opcode 214 variants (subwindow selection spells)
    local variants = BfBot.Class._DetectVariants(header, ability)
    if variants and #variants > 0 then
        result.hasVariants = true
        result.variants = variants
        -- Parent spell with only infrastructure opcodes (op214) may score too low.
        -- Inherit buff status if at least one variant exists. A selector
        -- cannot override the automatic exclusion of a detected stance;
        -- keep its choices available for an explicit user include instead.
        if not result.isBuff and not result.isToggle then
            result.isBuff = true
            result.isAmbiguous = false
        end
    else
        result.hasVariants = false
        result.variants = nil
    end

    -- An unresolved item graph needs manual inclusion. Discovering a variant
    -- cannot turn an incomplete automatic classification back into a buff.
    if result.analysisIncomplete or opcodeExtras.offensive then
        result.isBuff = false
        result.isAmbiguous = true
    end

    -- Cache and return
    BfBot._cache.class[cacheKey] = result
    return result
end
