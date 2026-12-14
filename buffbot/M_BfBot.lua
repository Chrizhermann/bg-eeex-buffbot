-- M_BfBot.lua — BuffBot Bootstrap
-- Engine auto-loads all M_*.lua from override alphabetically.
-- EEex's M___EEex.lua loads first, then M_BfBot.lua.
if not EEex_Active then return end

BfBot = BfBot or {}
if not io then
    BfBot._noIO = 1
end

Infinity_DoFile("BfBotCor")  -- Namespace, logging, shared utilities, caches
Infinity_DoFile("BfBotLoc")  -- file-backed localization with English fallback

if BfBot._noIO then
    EEex_Menu_AddAfterMainFileLoadedListener(BfBot._SafeCallback(
        "main.no_luajit_notice", function()
        Infinity_DisplayString(BfBot.L10N.Get("feedback.no_luajit"))
    end))
end

Infinity_DoFile("BfBotThm")  -- Theme palettes (must load before UI reads colors)
Infinity_DoFile("BfBotCls")  -- Classifier (standalone, uses BfBot._Print/_Log only)
Infinity_DoFile("BfBotScn")  -- Scanner (depends on Class)
Infinity_DoFile("BfBot5e")   -- 5E Spellcasting adapter (used by Scan + Exec)
Infinity_DoFile("BfBotExe")  -- Execution engine (depends on Scan, _GetName)
Infinity_DoFile("BfBotMp")   -- Multiplayer support / ownership probe (depends on _GetName)
Infinity_DoFile("BfBotFst")  -- Optional temporary simulation speed (native casting)
Infinity_DoFile("BfBotApz")  -- Auto-pause suppression for the duration of a run
Infinity_DoFile("BfBotPer")  -- Persistence (depends on Scan, Class)
Infinity_DoFile("BfBotSum")  -- Predicted books for casters not on the field yet
Infinity_DoFile("BfBotPln")  -- Shared plan model (depends on Scan, Class, Exec, Persist)
Infinity_DoFile("BfBotInn")  -- Runtime SPLs, leftover F12 innate cleanup
BfBot.Persist.Init()         -- Register marshal handlers for save/load
BfBot.Innate._EnsureSPLFiles()  -- Write the Quick Cast SPLs to override
BfBot.Innate.Init()          -- Reset leftover-innate cleanup when a game ends
BfBot.Fast.Init()            -- Restore temporary simulation speed on load/exit
BfBot.Apz.Init()             -- Drop a run's auto-pause record when the game ends

-- Late-join listener (issue #19): a summon spawning MID-RUN attaches to the
-- running cast as its own caster. Thin wrapper — the guarded, testable body
-- is BfBot.Exec._OnSpriteLoaded; resolving it through the namespace at fire
-- time means a hot-reloaded BfBotExe swaps in transparently. The guard flag
-- lives on the BfBot ROOT (module re-execution resets BfBot.Exec, never
-- BfBot), so a re-run of this file can never stack a second listener.
if not BfBot._lateJoinListenerRegistered then
    BfBot._lateJoinListenerRegistered = true
    EEex_Sprite_AddLoadedListener(BfBot._SafeCallback(
        "main.late_join", function(sprite)
        BfBot.Exec._OnSpriteLoaded(sprite)
    end))
end
Infinity_DoFile("BfBotUI")   -- UI logic (state, callbacks, .menu integration)
Infinity_DoFile("BfBotTst")  -- Test suite (remove for release)

-- Register for after-UI-load — menus are ready, safe to load .menu and inject
EEex_Menu_AddAfterMainFileLoadedListener(BfBot._SafeCallback(
    "main.menu_loaded", function()
    BfBot.UI._OnMenusLoaded()
end))
