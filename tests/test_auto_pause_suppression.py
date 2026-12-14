"""Behavioral tests for the auto-pause suppression module and its exec hooks.

The engine effect (no pause per cast) needs a real game; everything that can be
decided offline is here: what is written, when it is written, when it is put
back, and that every failure degrades to "the run still happens".
"""
from pathlib import Path

import pytest
from lupa.luajit21 import LuaRuntime


ROOT = Path(__file__).resolve().parents[1]
APZ_SOURCE = (ROOT / "buffbot/BfBotApz.lua").read_text(encoding="utf-8")
EXEC_SOURCE = (ROOT / "buffbot/BfBotExe.lua").read_text(encoding="utf-8")

# `optionValue` is the engine's CGameOptions field the option id maps to;
# `marker` is the [BuffBot] ini key; `sequence` records the order engine writes
# happen in, so the crash marker can be checked to precede the option write.
STUBS = """
optionValue = 1
marker = -1
sequence = {}
logEntries = {}
warnings = {}
changeCalls = 0
changeFails = 0        -- upcoming Infinity_ChangeOption calls that raise
changeIgnored = false  -- the binding accepts but does not apply the value
readFails = false
wall = 5000

function Infinity_GetOption(id, panel)
    assert(id == 31, 'option id')
    assert(panel == 10, 'panel id')
    if readFails then error('option read failed') end
    return optionValue
end

function Infinity_ChangeOption(id, value, panel)
    assert(id == 31, 'option id')
    assert(panel == 10, 'panel id')
    changeCalls = changeCalls + 1
    table.insert(sequence, 'option:' .. tostring(value))
    if changeFails > 0 then
        changeFails = changeFails - 1
        error('option write failed')
    end
    if not changeIgnored then optionValue = value end
end

function Infinity_GetINIValue(section, key, default)
    assert(section == 'BuffBot' and key == 'AutoPauseRestore')
    if marker == nil then return default end
    return marker
end

function Infinity_SetINIValue(section, key, value)
    assert(section == 'BuffBot' and key == 'AutoPauseRestore')
    table.insert(sequence, 'ini:' .. tostring(value))
    marker = value
end

function Infinity_GetClockTicks() return wall end

BfBot = {
    Exec = {
        _LogEntry = function(kind, message)
            table.insert(logEntries, kind .. ': ' .. message)
        end,
    },
    _Warn = function(message) table.insert(warnings, message) end,
}
"""


@pytest.fixture
def apz() -> LuaRuntime:
    lua = LuaRuntime(unpack_returned_tuples=True)
    lua.execute(STUBS)
    lua.execute(APZ_SOURCE)
    return lua


# ---------------------------------------------------------------------------
# Suppression
# ---------------------------------------------------------------------------


def test_suppression_clears_the_spell_cast_option_and_records_the_original(apz):
    apz.execute("assert(BfBot.Apz.Suppress('run'))")
    assert apz.eval("optionValue") == 0
    assert apz.eval("BfBot.Apz.record.original") == 1
    assert apz.eval("BfBot.Apz.record.applied") == 0
    assert apz.eval("marker") == 1
    assert apz.eval("changeCalls") == 1
    assert apz.eval("#logEntries") == 1
    assert "suppressed for this run" in apz.eval("logEntries[1]")
    assert apz.eval("#warnings") == 0


def test_the_crash_marker_is_written_before_the_option(apz):
    apz.execute("assert(BfBot.Apz.Suppress('run'))")
    assert apz.eval("sequence[1]") == "ini:1"
    assert apz.eval("sequence[2]") == "option:0"


def test_an_option_that_is_already_off_is_never_written(apz):
    apz.execute("optionValue = 0; assert(BfBot.Apz.Suppress('run'))")
    assert apz.eval("changeCalls") == 0
    assert apz.eval("marker") == -1
    assert apz.eval("BfBot.Apz.record == nil")
    assert apz.eval("#logEntries") == 0


def test_a_second_suppression_keeps_one_record_and_clears_a_stale_retry(apz):
    apz.execute("""
        assert(BfBot.Apz.Suppress('run'))
        BfBot.Apz.record.retry = true
        calls = changeCalls
        assert(BfBot.Apz.Suppress('run'))
    """)
    assert apz.eval("changeCalls") == apz.eval("calls")
    assert apz.eval("BfBot.Apz.record.retry == nil")
    assert apz.eval("optionValue") == 0


def test_an_unreadable_option_costs_the_suppression_only(apz):
    apz.execute("readFails = true; assert(not BfBot.Apz.Suppress('run'))")
    assert apz.eval("BfBot.Apz.record == nil")
    assert apz.eval("marker") == -1
    assert apz.eval("#warnings") == 1


def test_a_binding_that_ignores_the_write_gives_the_value_back(apz):
    apz.execute("changeIgnored = true; assert(not BfBot.Apz.Suppress('run'))")
    assert apz.eval("optionValue") == 1
    assert apz.eval("BfBot.Apz.record == nil")
    assert apz.eval("marker") == -1
    assert "did not accept" in apz.eval("warnings[1]")


def test_a_failed_option_write_never_leaves_the_marker_behind(apz):
    apz.execute("changeFails = 1; assert(not BfBot.Apz.Suppress('run'))")
    assert apz.eval("BfBot.Apz.record == nil")
    assert apz.eval("marker") == -1
    assert apz.eval("optionValue") == 1
    assert apz.eval("#warnings") == 1


def test_a_missing_option_api_degrades_to_a_no_op(apz):
    apz.execute("""
        Infinity_GetOption = nil
        Infinity_ChangeOption = nil
        assert(not BfBot.Apz.Suppress('run'))
        assert(BfBot.Apz.Restore('stopped'))
        BfBot.Apz.Tick()
    """)
    assert apz.eval("BfBot.Apz.record == nil")
    assert apz.eval("marker") == -1
    assert apz.eval("#warnings") == 0


# ---------------------------------------------------------------------------
# Restore
# ---------------------------------------------------------------------------


def test_restore_puts_the_players_value_back_and_clears_the_marker(apz):
    apz.execute("""
        assert(BfBot.Apz.Suppress('run'))
        assert(BfBot.Apz.Restore('complete'))
    """)
    assert apz.eval("optionValue") == 1
    assert apz.eval("marker") == -1
    assert apz.eval("BfBot.Apz.record == nil")
    assert "restored (complete)" in apz.eval("logEntries[#logEntries]")


def test_restore_removes_the_ini_entry_when_remove_api_exists(apz):
    apz.execute("""
        removed = {}
        function Infinity_RemoveINIEntry(section, key)
            assert(section == 'BuffBot' and key == 'AutoPauseRestore')
            table.insert(removed, key)
            marker = nil
        end
        assert(BfBot.Apz.Suppress('run'))
        assert(BfBot.Apz.Restore('complete'))
    """)
    assert apz.eval("#removed") == 1
    assert apz.eval("removed[1]") == "AutoPauseRestore"
    assert apz.eval("marker == nil")
    assert apz.eval("optionValue") == 1


def test_bitmask_engine_option_roundtrips_and_recovers_boolean_marker(apz):
    apz.execute("""
        optionValue = 512
        function Infinity_ChangeOption(id, value, panel)
            assert(id == 31 and panel == 10)
            changeCalls = changeCalls + 1
            optionValue = (value ~= 0) and 512 or 0
        end
        assert(BfBot.Apz.Suppress('run'))
        assert(optionValue == 0)
        assert(marker == 512)
        assert(BfBot.Apz.Restore('complete'))
        assert(optionValue == 512)
        assert(marker == -1)

        -- Also verify a boolean 1 marker recovers against the 512 bitmask engine
        optionValue = 0
        marker = 1
        BfBot.Apz.Tick()
    """)
    assert apz.eval("optionValue") == 512
    assert apz.eval("marker") == -1
    assert apz.eval("#warnings") == 1


def test_a_value_someone_else_changed_is_not_overwritten(apz):
    apz.execute("""
        assert(BfBot.Apz.Suppress('run'))
        optionValue = 1            -- player or another mod turned it back on
        writes = changeCalls
        assert(BfBot.Apz.Restore('stopped'))
    """)
    assert apz.eval("changeCalls") == apz.eval("writes")
    assert apz.eval("optionValue") == 1
    assert apz.eval("BfBot.Apz.record == nil")
    assert apz.eval("marker") == -1


def test_a_failed_restore_keeps_ownership_and_the_tick_finishes_it(apz):
    apz.execute("""
        assert(BfBot.Apz.Suppress('run'))
        changeFails = 1
        assert(not BfBot.Apz.Restore('complete'))
    """)
    assert apz.eval("BfBot.Apz.record.retry")
    assert apz.eval("marker") == 1
    assert apz.eval("#warnings") == 1

    apz.execute("BfBot.Apz.Tick()")
    assert apz.eval("optionValue") == 1
    assert apz.eval("BfBot.Apz.record == nil")
    assert apz.eval("marker") == -1


def test_a_clean_run_leaves_no_retry_state_behind(apz):
    apz.execute("""
        assert(BfBot.Apz.Suppress('run'))
        assert(BfBot.Apz.Restore('complete'))
        wall = wall + 60000
        calls = changeCalls
        BfBot.Apz.Tick()
    """)
    assert apz.eval("changeCalls") == apz.eval("calls")
    assert apz.eval("BfBot.Apz.record == nil")
    assert apz.eval("BfBot.Apz._lastTry == nil")
    assert apz.eval("marker") == -1


# ---------------------------------------------------------------------------
# The retry tick must never end a healthy suppression early
# ---------------------------------------------------------------------------


def test_tick_does_nothing_while_a_run_owns_the_option(apz):
    apz.execute("""
        assert(BfBot.Apz.Suppress('run'))
        calls = changeCalls
        wall = wall + 60000
        BfBot.Apz.Tick()
        BfBot.Apz.Tick()
    """)
    assert apz.eval("changeCalls") == apz.eval("calls")
    assert apz.eval("optionValue") == 0
    assert apz.eval("BfBot.Apz.record ~= nil")


def test_tick_does_nothing_without_a_record_or_a_marker(apz):
    apz.execute("wall = wall + 60000; BfBot.Apz.Tick()")
    assert apz.eval("changeCalls") == 0


# ---------------------------------------------------------------------------
# Crash recovery marker
# ---------------------------------------------------------------------------


def test_a_stale_marker_restores_the_option_on_the_next_tick(apz):
    apz.execute("marker = 1; optionValue = 0; BfBot.Apz.Tick()")
    assert apz.eval("optionValue") == 1
    assert apz.eval("marker") == -1
    assert "interrupted run" in apz.eval("warnings[1]")


def test_a_stale_marker_is_cleared_without_a_write_when_the_option_is_intact(apz):
    apz.execute("marker = 1; optionValue = 1; BfBot.Apz.Tick()")
    assert apz.eval("changeCalls") == 0
    assert apz.eval("marker") == -1
    assert apz.eval("#warnings") == 0


def test_a_failed_marker_recovery_is_retried_and_warns_once(apz):
    apz.execute("""
        marker = 1
        optionValue = 0
        readFails = true
        BfBot.Apz.Tick()
        BfBot.Apz.Tick()
    """)
    assert apz.eval("marker") == 1
    assert apz.eval("#warnings") == 0  # unreadable is not yet a failure to report

    apz.execute("""
        readFails = false
        changeFails = 3
        wall = wall + 5000; BfBot.Apz.Tick()
        wall = wall + 5000; BfBot.Apz.Tick()
        wall = wall + 5000; BfBot.Apz.Tick()
    """)
    assert apz.eval("marker") == 1
    assert apz.eval("#warnings") == 1

    apz.execute("wall = wall + 5000; BfBot.Apz.Tick()")
    assert apz.eval("optionValue") == 1
    assert apz.eval("marker") == -1


def test_a_pending_marker_blocks_a_new_suppression(apz):
    apz.execute("""
        marker = 1
        optionValue = 0
        readFails = true
        assert(not BfBot.Apz.Suppress('run'))
    """)
    assert apz.eval("BfBot.Apz.record == nil")
    assert apz.eval("marker") == 1


# ---------------------------------------------------------------------------
# Exec hooks
# ---------------------------------------------------------------------------

EXEC_STUBS = """
apzCalls = {}
wall = 10000

BfBot = {
    MAX_PRESETS = 8,
    MAX_SPELL_REPEATS = 5,
    Scan = {}, Class = {}, Innate = {}, Mp = {}, Persist = {},
    _cache = { class = {}, scan = {} },
    _Warn = function(message) table.insert(apzCalls, 'warn:' .. tostring(message)) end,
    _Print = function() end,
    _OpenLogAppend = function() end,
    _CloseLog = function() end,
    L10N = { Get = function() return '' end },
    Apz = {
        Suppress = function(reason)
            table.insert(apzCalls, 'suppress:' .. tostring(reason))
            return true
        end,
        Restore = function(reason)
            table.insert(apzCalls, 'restore:' .. tostring(reason))
            return true
        end,
        Tick = function() table.insert(apzCalls, 'tick') end,
    },
}

EEex_BAnd = function() return 0 end
EEex_Sprite_GetInPortrait = function() return nil end
Infinity_GetClockTicks = function() return wall end
"""


@pytest.fixture
def exec_lua() -> LuaRuntime:
    lua = LuaRuntime(unpack_returned_tuples=True)
    lua.execute(EXEC_STUBS)
    lua.execute(EXEC_SOURCE)
    return lua


@pytest.mark.parametrize("body,reason", [
    ("BfBot.Exec._state = 'running'; BfBot.Exec.Stop()", "stopped"),
    ("BfBot.Exec._state = 'running'; BfBot.Exec._Complete()", "complete"),
    ("BfBot.Exec._state = 'running'; BfBot.Exec._ForceComplete('test')", "watchdog"),
    ("BfBot.Exec._state = 'done'; BfBot.Exec._HardReset()", "execution reset"),
])
def test_every_run_exit_hands_the_option_back(exec_lua, body, reason):
    exec_lua.execute(body)
    calls = exec_lua.eval("table.concat(apzCalls, '\\n')")
    assert f"restore:{reason}" in calls


def test_the_safety_tick_runs_the_retry_before_its_maintenance_throttle(exec_lua):
    exec_lua.execute("""
        BfBot.Exec._lastSafetyTick = wall
        BfBot.Exec._SafetyTick()
    """)
    assert "tick" in exec_lua.eval("table.concat(apzCalls, '\\n')")


def test_a_throwing_apz_module_cannot_break_a_lifecycle_transition(exec_lua):
    exec_lua.execute("""
        BfBot.Apz.Restore = function() error('boom') end
        BfBot.Exec._state = 'running'
        BfBot.Exec._Complete()
    """)
    assert exec_lua.eval("BfBot.Exec._state") == "done"
    assert "Auto-pause: Restore failed" in exec_lua.eval(
        "table.concat(apzCalls, '\\n')")


def test_start_suppresses_after_the_queue_build_and_before_the_first_cast():
    build = EXEC_SOURCE.index("local byCaster, totalEntries, buildDetail =")
    suppress = EXEC_SOURCE.index('_apz("Suppress")')
    running = EXEC_SOURCE.index('BfBot.Exec._state = "running"')
    assert build < suppress < running


def test_the_bootstrap_loads_and_initialises_the_module_before_the_ui():
    bootstrap = (ROOT / "buffbot/M_BfBot.lua").read_text(encoding="utf-8")
    load = bootstrap.index('Infinity_DoFile("BfBotApz")')
    init = bootstrap.index("BfBot.Apz.Init()")
    ui = bootstrap.index('Infinity_DoFile("BfBotUI")')
    assert load < init < ui
