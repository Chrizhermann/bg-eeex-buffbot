# Changelog

## [1.19.0]

### Added
- **Scrolls and wands ([#123](https://github.com/Chrizhermann/bg-eeex-buffbot/issues/123)).** BuffBot lists usable, identified buff scrolls and individual wand powers with their remaining uses. Cast from quick slots or the backpack, choose targets and repeats, and skip active buffs. Scrolls use only the first power. Write Magic and Learn Spell are excluded even with a manual override.
- **Familiars and seventh companions ([#124](https://github.com/Chrizhermann/bg-eeex-buffbot/issues/124)).** Familiars and mods using the FAMILIAR allegiance can receive buffs without a summoner link. The Summons tab shows familiars with available buffs, including usable items. Non-casting party summons can also receive buffs. Unrelated quest allies remain excluded.

### Fixed
- Saved summon targets now reach the cast queue and party plan by identity. A missing, dead or packed recipient is skipped. Existing v10 saves keep their presets.

### Tested
- 2,308 offline tests cover inventory powers, usability, target resolution, save compatibility and existing gameplay features.
- In the BG2:EE 2.7.3.0 lab with EEex 1.3.1, all 31 phases passed and none failed. All 46 player-state fields compared before and after the run were identical.
- Quick-slot and backpack casts spent one use, with no scribing. A two-power test wand spent only the selected charge. A familiar received Aid, a pseudo dragon cast Blur, and a saved scroll target resolved after a fresh-process reload. An unlinked EA 4 ally remained excluded.
- Multiplayer, 5E Spellcasting, other game builds and third-party companion mods were not tested live for this version.

## v1.18.1 (2026-12-29) — Discover memorized-only innates and spells

### Fixed
- **Discover memorized-only innates and spells (`BfBotScn.lua`):** Characters and modded NPCs whose creature files store innate abilities or spells directly in `m_memorizedSpells*` without a matching entry in `m_knownSpells*` (such as Dusk NPC's *Infused Valor* `P_SP1D` and *Heroic Defense* `P_SP2D`) are now discovered by `BfBot.Scan.GetCastableSpells`. Phase 1b walks `m_memorizedSpellsMage`, `m_memorizedSpellsPriest`, and `m_memorizedSpellsInnate` (keeping such abilities visible even when all daily uses are spent at `count = 0`), and Phase 2 falls back to cataloging any remaining valid castable `GetQuickButtons` SPL entry (case-insensitively deduplicated while preserving `BFBT*` filtering and 5E wrapper handling).

### Tested
- Automated: 2,227 offline tests (including 4 new memorized-only / Dusk SPL regression tests in `tests/test_memorized_only_spells.py`).
- Live: the headless in-game suite (`BfBot.Test.RunAll()`) in a BG2:EE 2.7.3.0 lab with EEex 1.3.1, all 31 phases passed and none failed, plus a live lab probe using Dusk's `P_Dusk.cre` spell tables (`known = 0`, memorized `P_SP1D` x3 and `P_SP2D` x3) confirming discovery, buff classification, preset auto-merge, `SpellRES` casting (`activeP2 = 13`, count `3 -> 2`), and exhausted (`count = 0`) retention. Alternate engine builds (BG:EE, SoD, IWD:EE) and the full Dusk NPC mod install were not run live.

## v1.18.0 (2026-12-15) — Auto-Pause: Spell Cast suppression during buff runs

### Added
- **Temporary suppression of Auto-Pause: Spell Cast during buff runs (`BfBotApz.lua`, `BfBotExe.lua`, `M_BfBot.lua`):** Contributed by [robvoid](https://github.com/robvoid) ([#121](https://github.com/Chrizhermann/bg-eeex-buffbot/issues/121), [#122](https://github.com/Chrizhermann/bg-eeex-buffbot/pull/122)). Clears only the engine's *Auto-Pause: Spell Cast* option (option `31`, panel `10`) for the duration of a buff run so queued casts continue unattended without spacebar presses while enemy-sighted, trap, injury, and per-character auto-pauses keep working. Restores the player's setting on completion, stop, watchdog timeout, or hard reset, preserves mid-run external changes, recovers interrupted runs on the next world tick via `[BuffBot] AutoPauseRestore` (cleaned via `Infinity_RemoveINIEntry`), and guards player state across `BfBot.Test.AutoPause()` / `BfBot.Test.RunAll()` (`BfBotTst.lua`).

### Tested
- Automated: 2,192 offline tests passed (including 28 auto-pause unit/exec tests in `tests/test_auto_pause_suppression.py`, 90 `RunAll` player-state guard tests against bitmask `512`, `tests/test_eeex_compatibility_installer.py` with WeiDU 249, and all 23 non-symlink release-archive & 9-language WeiDU 249 installer tests in `tests/test_release_package.py`; 1 optional Pillow art check skipped, and 3 Windows `os.symlink` negative tests in `test_release_package.py` deselected due to unprivileged `WinError 1314`).
- Live: the headless in-game suite (`BfBot.Test.RunAll()`) in a disposable EET / BG2:EE 2.7.3.0 lab with EEex 1.3.1 passed all 31 phases with 0 failures (including `Auto-Pause Suppression`: 18/18 checks and post-suite restoration of option `(31, 10) = 512`), plus an unattended 4-cast `SpellRES` run (including two sequential casting-time-5 priest casts) completing 4/4 casts with *Auto-Pause: Spell Cast* enabled (`512` → `0` during the run → `512` on completion, `[BuffBot] AutoPauseRestore` cleanly removed via `Infinity_RemoveINIEntry`). Crash-kill mid-process and standalone BG:EE/SoD/IWD:EE binaries were verified offline and via `UI.MENU` option-ID inspection (`31`, panel `10`) rather than separate live engine launches.

## v1.17.1 (2026-12-11) — Multiplayer unassigned-caster read-only lock

### Fixed
- **Multiplayer unassigned-caster read-only lock (`BfBotUI.lua`, `BuffBot.menu`, `BfBotPln.lua`, `BfBotSum.lua`, `BfBotPer.lua`, `BfBotExe.lua`):** Characters, summons, and clones not assigned to the local player in multiplayer are now locked read-only as casters (`bbRemoteLock` empty-state notice and dimmed tab tooltip using existing 9-language `@508` `feedback.character_remote_control`, no `UDAux` creation or mutation on remote slots, all edit buttons and sub-menu handlers blocked, auto-selecting the first locally controlled character on open, and live refresh via `_SafetyTick` when Character Arbitration changes mid-session). All party members remain selectable as buff recipients in Target Picker and the Party Table, while `BfBot.Plan.ImportLegacy`, `BfBot.Summon.PredictedSummons`, `BfBot.Persist.BuildQueueForSummon`, and `BfBot.Exec._BuildQueue` skip remote-controlled casters and summon owners so guests loading a host save see no false `caster_not_controlled` warnings.

### Tested
- Automated: 2,193 offline tests.
- Live: the headless in-game suite (`BfBot.Test.RunAll()`) in a BG2:EE 2.7.3.0 lab with EEex 1.3.1, all 30 phases passed and none failed (including `[7] MP unassigned-caster UI & plan read-only lock`, 23/23 Multiplayer checks). Two live networked game instances over TCP/DirectPlay were not run.

## v1.17.0 (2026-12-10) — Classic Enhanced Edition UI themes, game-matched HUD button & unstretched 3-slice search bar

### Added
- **Classic Enhanced Edition UI themes (`BfBotThm.lua`, `BfBotLoc.lua`, `BFBOTFV1.PVRZ`, `BFBOTFV2.PVRZ`, `BFBOTFVS.PVRZ`, `BFBCHK4–6.BAM`, `MOS88994–88996.PVRZ`):** Added Classic EE light and dark palettes matching vanilla BG2:EE (`vbg2_light` / `vbg2_dark`: warm sandstone, crimson ruby corner bosses, bronze/gold tooled-leather plates), BG1:EE (`vbg1_light` / `vbg1_dark`: cool blue-grey chiselled granite, sapphire corner bosses, walnut-brown leather & hammered gold rims), and Siege of Dragonspear (`vsod_light` / `vsod_dark`: dark forged dragon-iron, ember cabochons, smoked-charcoal leather & burnished bronze rims). Fresh installs with no saved `[BuffBot] Theme` automatically match the running game (`BG2:EE`/`EET`/`IWD:EE` -> `vbg2_light`, `BG1:EE` -> `vbg1_light`, `SoD` -> `vsod_light`) while keeping existing INI preferences untouched, and all 6 color schemes are selectable across all 9 UI languages under **EEex Options → BuffBot → Color Scheme**.
- **Game-matched HUD actionbar button (`BFBOTAB.BAM`, `BfBotUI.lua`):** Rebuilt `BFBOTAB.BAM` (`54×54`, 3 cycles × 2 frames) docked at `52×52` next to `WORLD_ACTIONBAR` so the button automatically matches BG1 cool granite, BG2/EET/IWD warm sandstone & bronze, or SoD dark iron, with the native orange-red active ring.

### Fixed
- **Unstretched 3-slice search bar (`BFBSEAR.BAM`, `BuffBot.menu`, `BfBotUI.lua`):** Split the search bar into fixed left/right caps and a stretchable center span so the magnifying glass stays round across variable window widths, typed search text starts to the right of the lens, and `_SearchTextColor()` keeps query text crisp over the dark search well in light themes.

### Tested
- Automated: 2,188 offline tests.
- Live: the headless in-game suite (`BfBot.Test.RunAll()`) and 6 live OpenGL theme captures in a BG2:EE 2.7.3.0 lab with EEex 1.3.1, all 30 phases passed and none failed. Live BG:EE/SoD and IWD:EE runtime engine switching was verified offline rather than in separate engine labs.

## v1.16.4 (2026-12-09) — gate per-frame list render hook & persist EEex Options strings

### Fixed
- **Eliminate idle UI list-render hook stutter (`BfBotThm.lua`, `BfBotUI.lua`):** Gated EEex's global `Menu_LuaHook_BeforeListRenderingItem_Enabled` flag so list-cell font resizing only activates while `BUFFBOT_MAIN` is open (respecting any third-party list listeners), preventing per-frame Lua callbacks across unrelated game menus at high uncapped FPS.
- **Persist `BuffBot` tab translations across `L_en_US` reloads (`BfBotThm.lua`):** Re-registers `uiStrings.BuffBot_*` on `EEex_Menu_AddTranslationLoadedListener` and re-sorts `EEex_Options_Private_Tabs`.

### Tested
- Automated: 2,139 offline tests.
- Live: the quiet-lab check in a BG2:EE 2.7.3.0 lab with EEex 1.3.1 confirmed `BeforeListRenderingItem_Enabled == false` while `BUFFBOT_MAIN` is closed, `true` while open, `false` again after closing, and `BuffBot_Tab == "BuffBot"` surviving `L_en_US` translation reloads. Alternate engine builds and full multiplayer TCP gameplay were not run.

## v1.16.3 (2026-12-09) — multiplayer guests keep their presets across save loads

Fixes the multiplayer guest persistence bug where reloading a host's save overwrote every guest character's BuffBot presets with the host's configuration.

### Fixed
- **Multiplayer guests keep their presets across loads and restarts.** When running as a connected multiplayer guest (`BfBot.Mp.IsMpGuest()`), BuffBot now persists your controlled characters' configs, classifier overrides, and clone/summon setups locally on the guest client (`buffbot_mp_guest.lua` in the game root, with automatic hex-encoded `baldur.ini` fallback when file I/O is disabled) and re-applies them automatically after the host's save finishes seating the party.
- **Party preset tabs and Quick Menu stay aligned on the guest.** Because the right-click actionbar Quick Menu and clone presets read from Slot 0 (`Protagonist`), BuffBot also synchronizes the guest's preset tab names, categories, Quick Cast/Auto-Order flags, and guest-edited summon/clone presets locally without altering the host's save data.
- **Mid-session Character Arbitration and guest UI ergonomics.** Handing character control to a guest mid-session automatically restores their saved preset (and refreshes an open BuffBot panel immediately), and opening BuffBot as a guest defaults to your first locally controlled character instead of the host's Slot 0.

### Added
- **Multiplayer host/guest detection (`BfBot.Mp.IsMpHost`, `BfBot.Mp.IsMpGuest`)** backed by engine `CChitin.cNetwork` flags (`m_bConnectionEstablished` / `m_bIsHost`), failing closed in single-player or when network fields are unavailable.
- **Sandboxed local guest store & tests:** Safe chunk loader rejecting bytecode/globals, 12 offline unit/integration tests in `tests/test_mp_guest_persistence.py`, active-state guard coverage in `tests/test_runall_restores_player_state.py`, and in-game host/guest verification (`[5]` and `[6]`) in `BfBot.Test.Mp()`.

### Tested
- Automated: 2,137 offline tests.
- Live: the headless in-game suite (`BfBot.Test.RunAll()`) in a BG2:EE 2.7.3.0 lab with EEex 1.3.1, 917 checks passed and none failed. Two live networked game instances over TCP/DirectPlay were not run; multiplayer host/guest flag transitions and save-unmarshal overwrites were exercised through the in-game lab suite and offline runtime simulations.

## v1.16.2 (2026-11-16) — complete Italian translation

Updates the Italian catalog (`buffbot/lang/italian/setup.tra`) to cover all
current BuffBot features, contributed by
[Sauler89](https://github.com/Sauler89) ([#119](https://github.com/Chrizhermann/bg-eeex-buffbot/pull/119)).
No runtime Lua, menu, installer or save schema changes.

### Changed
- **Complete Italian localization.** Translates the 59 strings added since the
  first Italian release — active-buff refresh settings, the caster/recipient
  views, party-table filters, order and feedback, clone planning and the
  optional-LuaJIT installer notice — and brings 13 existing descriptions up to
  date, including the measured text-size limit, Force All and inventory item
  swapping (72 updated entries across the 252-entry catalog).
- **Consistent Italian game and UI terms.** Keeps official Italian spell names
  (*Ingannare*, *Ologramma*, *Simulacro*, *Pelle di Pietra*), matches every
  quoted option or button label to the catalog entry it names, and uses
  gender-independent wording (*Su di sé*, *La voce "{buff}" è bloccata*) across
  shared UI messages.

### Tested
- Automated: 2,124 offline tests, including WeiDU 249 Italian archive install
  and LuaJIT runtime catalog coverage.
- Live: the headless in-game suite (`BfBot.Test.RunAll()`) in a BG2:EE
  2.7.3.0 lab with EEex 1.3.1, 909 checks passed and none failed, plus a live
  Italian catalog smoke check opening both caster and recipient views in the
  same lab. Visual caption fit across alternate resolutions and engines was not
  checked in game.

## v1.16.1 (2026-11-08) — what the game files hold no longer hides a spell

Part of the collection-wide rule of 2026-11-07: game data never stops, warns
or hides anything. No save schema change, and nothing about casting moves for
an unchanged 5E Spellcasting install.

### Changed
- **5E Spellcasting messages go to the log, not the console.** Unreadable
  column labels, table rows without a usable MEM/CAST target, a missing
  SPLSTATE.IDS entry and an unavailable wrapper are recorded once in the
  diagnostic log instead of being printed in the game.
- **A hand-edited 5E wrapper stays in the catalog.** A wrapper whose cast
  effect names no CAST candidate of its table row used to be hidden. Now the
  table's CAST candidates still win when the wrapper names one, the first
  readable cast target is the fallback, and one log line says so.
- **A failed 5E overlay keeps the scanned catalog.** It used to close every
  5E row; the scanned spells now stay, with a log line.
- The 6-second cap on a wrapper's declared refresh delay stays: it refuses
  nothing, it only bounds the wait.

### Tested
- Automated: 2,123 offline tests.
- Live: the headless in-game suite (`BfBot.Test.RunAll()`) in a BG2:EE
  2.7.3.0 lab with EEex 1.3.1, 909 checks passed and none failed. A
  hand-edited 5E wrapper was not tried in a live game.

## v1.16.0 (2026-11-04) — a summon can be buffed, and the table is finished

### Added
- **A summon can be the recipient of a cast.** A cleric can put Stoneskin on
  the Planetar standing next to him, and a Simulacrum can be protected by
  the party that made it. Until now summons were casters only: they could
  buff the party and themselves, and nothing could buff them -- which with a
  plannable clone made a caster nobody could keep alive.

  BCS cannot name a specific creature, only `Myself` and `Player1`-`Player6`.
  EEex can, through OBJECT.IDS 117 `EEex_Target("key")`, which resolves at
  action-evaluation time from a table on the caster's own UDAux. The
  recipient is stored there immediately before the action is queued, because
  an action resolves its target when it RUNS; it is re-resolved by object id
  plus name and its allegiance revalidated at every step, since object ids
  are fresh per spawn and a queue is built frames before it runs.

  A summon target is stored as `sum:<identity>`. The prefix is load-bearing:
  a summon identity can be a bare script name, which is indistinguishable
  from a character of the same name, and `tgt` already holds character names.

- **The target picker offers them, and lost its six-row limit doing it.**
  Six rows was the party cap written into geometry -- six hand-placed blocks
  of four elements at fixed coordinates -- and a party can have several
  summons out. The strip is now one scrolling list, the way the party table
  and the import list already are: 259 lines of menu became 57, and the cap
  is gone rather than raised. A summon's row reads as the creature, not as
  the `sum:` key behind it.

- **Repeat and Variant work in the party table**, finishing what the cast
  order started. Each writes to **every owner** of the row, the way Up and
  Down already renumber every owner's preset -- a row aggregates everybody
  who could supply the buff, so neither is the caster view's operation moved
  across. Repeat sets all owners to the same number rather than stepping
  each from its own: the button shows one value, so pressing it must leave
  the party at what the button says.

  A row shows the **highest** repeat its owners ask for, with a `*` where
  they disagree. Highest because it is the one true statement about the
  party: if anybody casts it three times, three casts happen.

### Changed
- **A cast aimed at a summon is uninterruptible and does not wait for the
  aura**, which no other cast in a run does. That is measured, not chosen:
  the ordinary spell action never completes through `EEex_Target` and jams
  the caster past recovery, while the forced one lands. Since a forced cast
  debits nothing, BuffBot spends the slot itself first -- the same shape the
  variant path has always had.
- **An item or a 5E-converted caster refuses a summon recipient**, with the
  reason in the log. Neither was measured through `EEex_Target` and the
  ordinary action jams on it, so a stated gap beats a hopeful one.
- **A summon that expires mid-run is dropped quietly.** A party member who
  leaves is a fault worth reporting; a summon running out is ordinary churn,
  and the engine already skips an unresolvable target and carries on.

### Lab
- Six runs to answer one question, and five of them were defeated by my own
  instrument -- each defect looked exactly like a finding, so the probe
  carries all five as comments. A spell the cleric knew but had **not
  memorized**, so the ordinary cast blocked and every trial reported
  nothing. No baseline at all, so "nothing happened" could not be told from
  "this caster cannot cast this spell". The control aimed at the **Project
  Image's own owner**, locked moments earlier, which jams the caster
  unrecoverably and silently poisoned every later trial. The jamming trial
  running before the clean ones. And the clone expiring before the last
  trial in the safe order.
- What the sixth run measured, every verdict read back from the recipient's
  own effect list: the forced cast **lands** on an allied clone; the
  ordinary one **never completes**; a key resolving to nobody lets the queue
  **advance**, so an expired summon needs no watchdog; and two keys on one
  caster each hit their own target, so one key per caster is enough.
- Bycatch for #107, at the cost of two of those runs: **a Project Image's
  owner cannot RECEIVE a cast either.** The policy knew the owner lock as a
  caster lock; it is both.
- The picker's summon row has no screenshot, because planning a clone does
  not put one on the field. The probe reads the row list after a real
  conjure instead: with an image out it reports four rows, the clone among
  them, labelled with its name. The capture does show the new list rendering
  correctly with its party rows greyed under a self-only lock, which is the
  regression that mattered.
- `Repeat: 1` floated over the table's list in its first capture, still on
  the caster view's coordinates -- the same mistake as Up landing on top of
  Import. Unhiding a control is not enough; it has to be positioned.
- Three panel test harnesses loaded the panel without the executor, which
  the panel has reached into for two dozen things all along. One of them
  replaced `BfBot.Exec` wholesale. Both are fixed; the gap predates this
  release and only showed when a target's displayed name started asking
  whether a value names a summon.
- 22 new tests offline, **2122** in total. In-game suite headless: **909
  checks, 0 failures.**
- New engine surface: `EEex_AIBase_SetStoredScriptingTarget` and
  `EEex_AIBase_GetStoredScriptingTarget`, both in the pinned set, and the
  `EEex_Target` scripting object, which exists in EEex 1.2.0 as well as
  1.3.1.

## v1.15.0 (2026-11-04) — the table sets the order, a clone joins the plan

### Added
- **The party table can show and change the cast order.** The table became
  the place where buffs are chosen in v1.13.0, but every per-spell control
  stayed behind in the caster view -- including the two that matter most once
  a plan has forty rows. Up, Down, Sort and the automatic-order toggle could
  not simply be unhidden: `Plan.ByGroup` sorts by display name, and moving a
  row up an alphabetical list means nothing. So the table gained a second
  reading, switched beside the filter:

      List: A-Z          how a buff is found among forty
      List: cast order   what the plan will do, and where Up/Down work

  A row's place in the cast order is the **earliest priority any of its
  owners gives it**: a buff two characters cast has two, and the earliest is
  when the party first sees it. Rows nobody has chosen have none and sort
  last, because they are not in the order at all. Ties keep the name order
  underneath, so the list does not shuffle between refreshes.

  Moving a row renumbers every owner's preset, so what is on screen is true
  for each of them. That flattens a per-character order into the party's,
  which is a real trade-off and the reason A-Z stays the default rather than
  the cast reading being the table's only one.

  Enable and Target deliberately stayed behind, because the cell is already
  both. Add, Remove, Repeat and Variant are still missing: a table row has
  several owners, so "remove" is not the operation it is in the caster view,
  and each needs its own answer rather than a button moved across.

- **One switch plans casts from a Project Image or a Simulacrum.** `Clones:
  off / image / simulacrum / both` in the party table's footer. Ticking the
  creation spell was always possible -- `SPWI703` classifies as a buff like
  any other, and ticking it already added a planned caster and its Summons
  tab -- but nobody finds it among forty rows, or guesses that ticking it
  means "and then the image casts things".

  It is a **shortcut over the rows, not a second place the state lives**: it
  ticks and unticks the creation entries that are already there, so there is
  one truth and a player who prefers the row gets the same result. Stored
  like the order toggle, as a bounded value on the preset with absence
  meaning off, so nothing migrates and a corrupt value heals into off rather
  than into a fourth state. One number holds both kinds, so "both" needs no
  second field.

- **A cast that waits on a clone looks like one.** A chip filled by a
  predicted caster is a promise about a creature that is not on the field
  yet, and it looked exactly like a promise about somebody standing there.
  The cell is about 8% of the panel's width and chips have no tooltip, so the
  two lines they do have carry it: the name takes a colour of its own, and
  the duration line says which kind of clone the cast waits on. A duration
  for a creature that does not exist is the less useful of the two things
  that line could say -- the conjuring is what can fail. A problem still wins
  the colour: a cast that will not happen matters more than what it would
  have waited on.

### Fixed
- **The plan no longer promises casts a Project Image takes away.** A planned
  image freezes its owner and the executor drops whatever they were going to
  cast after it, while the table went on promising those casts anyway. Those
  sources now carry the puppet-lock reason, and **only the ones after the
  creation**, because the executor drops what follows the image cast, not
  everything the owner has. Which makes "move the buff before the image" the
  player's way out, and that only became possible with the cast order above.
  A Simulacrum freezes nobody, and a better reason is never overwritten:
  "nobody can cast this" says more than "the image would have frozen you".

- **An image inherits what freezing its owner costs them.** A clone's preset
  seeds from its owner's, which is right as it stands for a Simulacrum: it
  has its own slots and the owner keeps casting. A Project Image is different
  in two ways that point the same direction -- it freezes its owner, and it
  draws from the owner's **own** slots, so an entry they still cast first is
  one the image must not redo out of the same budget. It therefore arrives
  switched on only for the entries after the creation, and the creation
  itself is never handed to it, because an image conjuring an image is not
  what anybody meant. Every row still arrives, since this is a default and
  not a filter.

- **A missing spell table no longer reads as a book with no slots.** `S.Rule`
  answered 0 for a 2DA that does not exist, breaking the one distinction the
  prediction makes a point of: that "no rules" and "no slots" must not look
  alike. `EEex_Resource_Load2DA` does not answer nil for a missing resource
  -- it hands back a table with no rows, which the loader cached as a
  perfectly good set of rules, and every lookup fell through to the `or 0`.
  Found by the new in-game phase on its first run, not by a test.

### Lab
- An in-game phase for the clone prediction, which is what found the defect
  above. v1.14.0 shipped 93 offline tests for the prediction and nothing in
  the in-game suite, and the parts that touch the engine were exactly the
  uncovered ones: reading a member's stats and memorized books, reading a
  2DA, reading a creature file, building the predicted tabs. The phase
  reports what it could and could not exercise rather than passing quietly --
  on the lab save it read a level-18 mage (drain 7, 16 uses as an image
  against 13 as a Simulacrum) and skipped the tab checks, because no preset
  there enables a creation.
- The guard that stops an in-game phase from writing player state knew only
  direct `Persist` calls, so a phase reaching `GetSummonPreset` through
  `BfBot.UI._EnsureSummonPreset` looked writer-free. Proven by unregistering
  the new phase and watching the test fail.
- Two rules were checked by inverting them rather than by assertion alone:
  widening the puppet-lock reason to everything the owner has fails the one
  test that describes the before/after line, and inverting the seeding cut
  fails exactly the three that describe it.
- The chip marking has no picture. The lab save's mage has only self-only
  buffs, so his image never wins a recipient cell; `tools/lab_screenshots.py`
  gained `--clones`, the shot was taken, and the marking correctly did not
  appear. Nine tests cover it instead.
- 42 new tests offline, **2070** in total. In-game suite headless: **909
  checks, 0 failures**, 31 phases.
- No new engine surface. Every EEex name the new code uses was already in the
  pinned set.

## v1.14.0 (2026-11-03) — a clone you can set up before you have it

### Added
- **A Project Image or Simulacrum can be configured before it is conjured.**
  It gets a tab in the Summons view as soon as a preset is set to create it,
  showing the book it *will* have, with the entries pre-filled the same way a
  live clone's are -- the owner's own preset intersected with what the copy
  can actually cast.

  The reason this works rather than being a second, parallel config: a
  predicted tab carries the identity the real spawn will have. A clone's
  identity is its owner, so what you switch on beforehand is literally the
  preset the clone reads when it arrives. Nothing is copied over, nothing has
  to be reconciled, and a clone that is already standing there keeps its own
  tab rather than being shadowed by a predicted one.

  Until now the Summons view was built from creatures on the field, so a
  Simulacrum had no tab until it existed -- and by then the run was over. The
  only way to use one was to conjure it, watch it do nothing, and set it up
  for next time.

- **The predicted book follows the engine's own copy rules**, because a
  prediction that is merely plausible would promise casts that never happen.
  A Simulacrum loses `floor(2 * average level / 5)` levels, and in a dual
  class the engine's average-level query reads the first level field rather
  than a mean of the halves -- so that is what is used, not a fairer-looking
  rule. Capacity comes from the class's own spell table, plus a specialist's
  extra slot, plus the Dragon Disciple's kit slot on top of its reduced table,
  plus a cleric's or druid's Wisdom bonus. Equipped slot bonuses are
  deliberately left out: they survive on the copy but do not refill its book.

  Memorized spells are all kept first and only then cut to the reduced
  capacity, in the engine's own name order. Filtering the buffs out first
  would invent slots, because the entries that would have been cut are no
  longer there to cut. A Simulacrum re-memorizes; a Project Image keeps the
  owner's spent uses. A sorcerer or shaman holds no prepared list at all, so
  the copy is rebuilt from the known choices and the class capacity.

  When the spell-slot tables cannot be read, the prediction refuses and says
  so. "No slots" and "no rules" must not look alike.

- **What a spell creates is read off the installed data**, never from a name.
  The scan follows a wrapper spell into its child and into its effect file,
  and reports clones and summoned creatures with the opcode that delivers
  them. A summoned creature's own book is read from its creature file, with
  every section checked against the file's real size first -- so a Planetar
  that cannot buff anybody is not offered as a caster, and a creature nobody
  can read is not guessed at. Mislead copies no book and is deliberately not
  treated as a caster.

### Changed
- **A planned clone and its owner share one budget where the engine does.** A
  Project Image carries the owner's spent slots, so the pair has one set of
  casts between them rather than two; a Simulacrum re-memorizes and gets its
  own. Without that the plan would hand out the same Haste twice, once from
  the caster and once from their image.

### Fixed
- **A planned Simulacrum would have cast nothing at all.** Its pool was left
  empty, so the allocator never gave it anything: the panel showed a complete
  plan that silently did nothing. Caught while working out where the cast
  ordering belonged, not by a test.

### Lab
- The ordering step this release was supposed to need does not exist, and
  finding out why is most of what the work learned. The shared plan model
  drives the panel; the cast path is still the per-caster builder, and its
  queue builder has no caller outside the tests. Following the real path
  showed that both remaining steps were already done: a clone that appears
  mid-run already joins the running cast and runs its own preset, and
  "creator before dependent" is the engine's own order, because a clone
  cannot join before the cast that creates it has resolved. A creation that
  fails simply produces no clone while every other caster carries on.
- 93 new tests offline, **2028** in total. The prediction core takes its
  spell-table lookup as a parameter, which is what lets every rule above be
  pinned without a game. Writing them caught the first fixture: a level-12
  caster's Simulacrum reads the table row for level 8, not 12, so a table
  supplied for the owner's level silently gave it no spells at all.
- In-game suite headless: **887 checks, 0 failures.**
- No new engine surface. Every EEex name the new code uses was already in the
  pinned set.

## v1.13.0 (2026-11-03) — a table you can work in

### Added
- **The party table is where buffs are chosen now, not just where they are
  read.** Every buff anybody in the party can cast has a row -- not only the
  ones a preset already plans -- and every recipient has a checkbox. Ticking
  one is how a buff is added; there is nothing else to open.

  A cell says two things at once, and the glyph carries both:

  | | |
  |---|---|
  | `[x]` | chosen, and somebody will cast it |
  | `[~]` | chosen, and only some of the repeats are covered |
  | `[!]` | chosen, and nobody can |
  | `[#]` | chosen and locked |
  | `[+]` | covered by the Party cast on this row |
  | `[ ]` | not chosen, but possible |
  | `[-]` | not chosen, and not possible |

  Two of those are ours rather than the reference UI's. `[~]` exists because
  repeats are ours: three Blesses with two casts available is neither done nor
  missing, and it is the case a player acts on. `[#]` exists because `lock` is
  in the config schema, and a cell that silently refuses a click is worse than
  one that says why. The twenty-three reasons behind `[-]` stay reasons rather
  than becoming glyphs -- one each would be unreadable -- so the cell says it
  is not possible and the refusal says which reason.

  Whether a cell can be ticked is decided by the planner's own gate, so the
  table never offers a tick the plan would then refuse. Ticking writes into
  the owning character's preset, which is where the config lives: "Minsc gets
  Bless" is Bless switched on in some cleric's preset with Minsc among its
  targets. The cell remembers which caster that is, so unticking undoes
  exactly what ticking did instead of writing somewhere else.

  The **Party** cell means everybody, not one area cast. For an area spell
  that is one cast; for a single-target one it fans into a cast each, which
  is what the target "party" has always meant in a preset. It reads back as a
  statement about the members: all of them chosen is planned, some of them is
  partly covered, none but possible is open.

- **A filter for what the table lists**, cycled by one button in the search
  row: all, planned, not chosen, problems. "Not chosen" answers what else the
  party could be using now that every castable buff has a row. "Problems" is
  the one that cannot be eyeballed -- a buff that is ticked and will not
  happen -- and it cuts across both of the chosen states.

- **The character tabs narrow the table to one recipient.** Click a character
  and the table shows what *they* receive and where it comes from; click the
  same tab again and it widens back. The Party cell always stays, because a
  cast that covers everybody covers them too, and a buff nobody could ever
  give them is dropped while one that could is kept -- "what else could this
  character get" is the other half of the question. In the caster reading the
  tabs still choose whose spellbook is being edited; before this they were
  live and changed nothing here, which is exactly how it was reported.

### Changed
- **The two view switches look like switches.** They were drawn with the tab
  art, so a lit one read as "a tab somebody selected" and tinting the caption
  changed nothing that mattered. They take the raised plate, carry the chrome
  set's circular-arrow glyph, and their caption is a gold nothing else in the
  panel uses.
- **The text-size setting says what it cannot do.** Measured in a lab: the
  face the list and its headers use shrinks but does not grow, so Large and
  Huge move only the title and the button captions. Tiny and Small do what
  they say. Filed as #112; the description no longer implies otherwise.

### Fixed
- **A tick wrote nothing at all.** The projection worked out which caster's
  preset a tick belonged in and the row builder dropped it, so every click
  landed in the "nobody could cast this" branch and the checkboxes were
  decoration. Found by the in-game phase on its first run.
- **The Party cell read "not possible" one frame after being ticked**, for
  the reason above: `tgt = "p"` leaves no party-wide request to read, and the
  cell was asking whether one cast could cover everybody. Same phase, same
  run.

### Lab
- A **Party Table** phase in the in-game suite, 27 checks, including the
  round trip no offline test can reach: tick a free recipient, read it back
  out of the caster's own preset, untick it, confirm the recipient is gone --
  and that a refused click says why rather than doing nothing. It found both
  of the defects above, which is what it was written for. **30 phases**, green
  headless.
- 69 further tests offline: `ByGroup` rebuilt around a cell per recipient,
  the seven states and how they classify, the Party cell's own rule, the
  filter's four positions and that planned and not-chosen are opposites, the
  character filter including what it keeps and drops, the write target a cell
  has to carry, and the switch art. **1934 tests** in total.
- The text-size measurement that became #112: ink height of the same words at
  four settings, which is how "Large does nothing to the table" stopped being
  an impression and became a number.

## v1.12.9 (2026-11-02) — the frame meets its corners

### Added
- **Five text sizes instead of three.** BuffBot's section of the Options menu
  now offers Tiny and Huge beside Small, Medium and Large -- Tiny is 70% and
  Huge 140% of the engine's own size, where Small was already 85%. The three
  old steps keep the numbers they are stored under, so nobody's panel resizes
  itself on upgrade; the column simply lists them smallest to largest.

### Changed
- **Delete Preset sits with Rename and New.** It acted on the preset and sat
  two rows below among the controls for spells, which is where it was looked
  for and not found ("der Delete-Preset-Button nicht bei Rename oder New",
  reported in game). It takes its width from the preset tabs, so it uses the
  compact caption and a tab loses 14 pixels at eight presets. It still greys
  out rather than leaving a hole where it was, which is the rule the footer
  has always followed. The variant row's second copy is gone with it -- there
  is one Delete now, in a row that does not change shape.

### Fixed
- **The frame meets its corners.** Each corner of the panel showed a short
  break between the diagonal ornament and the straight rail, and the rails
  "nicht abschließend mit den Ecken" was exactly right. A corner cell in the
  9-slice atlas is 38x28, but the art inside it is not: BG2's top-left boss
  covers 27x25 of its cell, flush with the outer corner, so laying the rail
  only *between* the corner cells left the frame open for the 11 columns and
  3 rows of padding. The rails now run the whole edge and the corners are
  composited over them, which costs nothing where a corner is opaque and
  closes the frame where it is not. The registered slices did not change.

### Lab
- 7 further tests offline: every text-size step and its multiplier, Delete
  Preset's new home and that it still greys rather than vanishes, and both
  frame properties the corner fix is about -- all four atlas edges closed, and
  the centre still clear so the panel shows through. **1877 tests** in total,
  in-game suite green headless at 29 phases.
- **Party portraits on the recipient chips: measured, and not possible.** The
  third attempt settled it. The engine's portrait control is not bounds-checked
  (the "draw nothing" value for an unused chip crashed the process), it ignores
  the list's clip rectangle (the row below the last visible one painted its
  faces over the footer) and it ignores declaration order, so nothing drawn
  later can cover them. A party member's portrait resref is not reachable
  either: the live sprite keeps only the loaded bitmap. And the scroll offset
  cannot be read or written from Lua -- a list item's `top` and its
  scrollbar's both accept a value and move nothing -- so the visible window
  cannot be used to suppress the faces of a partly visible row. All of it is
  in the knowledge base rather than only in a commit message, and it turned up
  one latent defect of our own, filed as #110.

## v1.12.8 (2026-11-02) — the whole party on one page

### Added
- **The panel can show the whole party at once** (#81, step 3). A second
  reading of the same plan, one button away: the character row's right-hand
  side now carries a By caster / By recipient toggle, and the second reading
  replaces the per-character spell table with one row per buff -- its icon,
  what kind of thing it is, how many casts of it are still unspent, how long
  it lasts, and then everybody receiving it as a chip with their name and
  their own duration.

  It reads the way the question is asked. "Is Haste covered" is one row with
  the whole party on it. "What does Minsc get" is one column of chips read
  downwards, or his name typed into the search box. A party-wide cast is a
  single chip saying **Party**, never six identical ones -- the point of
  casting it is that it covers everybody. A character who will not get what
  the preset promised them is amber and says why, because grey would read as
  switched off and therefore fine.

  It rewrites nothing. Both readings are projections of the one plan, so
  switching is a view change and an edit in either place is the same edit.
  The caster reading stays the default until the other has been lived with.

  The toggle has a reserved slot of its own beside the Summons one, which is
  #100's lesson applied rather than relearned: a control squeezed in among
  the summon tabs, the paging cluster and the full-width empty-state label
  ends up underneath whichever of them is live, and then cannot be clicked.
  Reserving costs tab width; sharing costs the button.

- **The plan can be read by recipient** (#81, step 3's foundation). The caster
  view asks what Jaheira will do; the recipient view asks who is protected and
  who is missing something. `BfBot.Plan.ByRecipient` is that second reading of
  the same requests -- a projection, not a second store, so an edit in either
  view is the same edit because there is only one plan underneath.

  Per character in portrait order it reports the entries aimed at them, how
  many are fully planned and how many fall short. Three things it gets right
  that a naive grouping would not: a party-wide cast appears under **every**
  character it lands on, because being protected by somebody else's Chant is
  being protected, and all of them point at the one shared entry; repeats
  collapse back into the single line a player edits, so three Blesses read as
  "3 of 3" rather than three rows; and a switched-off request is listed as
  short with its reason rather than hidden, because "nothing is planned for
  Minsc" and "everything for Minsc is off" must not look the same.

  Nothing in the panel uses this yet -- the view itself is the next step.

### Fixed
- **Uses says how many there are.** It said "8/9" for nine potions, which is
  true -- eight of them are still unspent once the preset has claimed one --
  and reads like charges on a potion that has none ("das verstehe ich nicht",
  reported in game). A column headed Uses is read as how many you have, so
  that is what it shows now: **9**. What the preset reserves moved into the
  cell's tooltip, where it costs nobody a second look, and the shortage was
  never only in that number anyway -- a character the preset cannot reach has
  an amber chip saying why.

- **The parchment theme is readable again.** BG1's is the one colour scheme
  whose panel is light, and its quiet tone was *lighter* than its body text,
  which is backwards: the use count and the line under each buff's name
  washed out into the parchment. That tone is now darker than the text rather
  than lighter. The other two light schemes were never affected -- their
  panels are dark stone, whatever their names say. Quiet text that sits on a
  chrome plate got a colour of its own (`btnTextDim`), because a plate is
  dark in every scheme and one value could never suit both.

- **Reset no longer sits on the frame's corner.** The corner piece is 38
  pixels wide and sits on the panel's own corner; the button ran 26 of them
  into it, so the boss drew over its right-hand edge.

- **The recipient view, the first time it was looked at.** It had never been on
  a screen: offline tests cover the projection and the cells, and all 1780 of
  them were green, but nothing offline can reach `Plan.Snapshot`, so nothing
  ran the path from the live party to the rows. A lab capture on BG2:EE
  2.7.3.0 found four defects at once, all now fixed and all now covered.

  The list drew at the coordinates written in the `.menu` file — straight over
  the title, the tabs and the search box — because `_Layout` had never heard of
  it. It now gets the caster list's rect, and the reading the panel is in has
  become layout state: the switch is a refresh, not a resize, so the staleness
  guard that already watched the tab counts watches it too.

  Every character read "Nothing planned" for a preset holding ten buffs,
  because the view handed `ImportLegacy` a field no module defines where a
  preset index belongs, and then assigned the result of a normalizer that
  rewrites in place and answered nothing. The normalizer now returns its list,
  so the trap is closed rather than stepped around.

  The source column — "from Jaheira", "no caster" — was bright magenta in all
  six palettes. That is `_T`'s deliberate signal for a colour key that does not
  exist, and `textDim` is not one. Every key the panel asks for is now checked
  against every palette offline.

  And the footer still carried the row that edits a caster's spell: Enable,
  Target, Up, Down, Sort, Order, Add and Remove, none of which have anything to
  act on in a reading that has no caster row selected. That row is gone there,
  the list takes the height back, and the column captions are now the four this
  reading actually has — Receives, Buff, From, Times.

- **No party portraits on the chips, and the reason is worth writing down.**
  The first build put each recipient's face on their chip, which is what the
  reference UI does. The engine's portrait control cannot live in a list: it
  is not bounds-checked, so the "draw nothing" value for an unused chip slot
  crashed the process outright, and it ignores the list's clip rectangle, so
  the row below the last visible one painted its faces over the footer and
  scrolling would have done the same over the column headers. Nothing else
  reaches a party member's portrait resref -- the live sprite keeps only the
  loaded bitmap -- so the chips carry the name instead, which is what they
  were there to say. The buff and item icons, which clip correctly, stay.

- **The search box works in the second reading.** It filtered the caster list
  only, and sat there doing nothing in the other one. It now asks the same
  question from the other side: a buff name narrows the table to that buff,
  and a character's own name narrows it to what they receive. The footer's
  totals keep counting the whole plan, so a search never quietly rewrites how
  much of the party is covered.

### Lab
- **Seen on a screen.** `tools/lab_screenshots.py` grew `--perspective` and
  `--targets`, so a run can capture either reading of a preset with real party
  targets, and `tools/lab/lab_shot.lua` now reports the plan along the whole
  chain — requests, normalized, expanded, decisions with their reasons — beside
  the rows the view built. That report is what found the empty plan; a
  screenshot alone would only have shown three characters receiving nothing.
- A **Party Table** phase in the in-game suite, 17 checks: that every row
  names a buff and carries what a write needs, that every cell answers a string
  including past the end of the table, that no cell asks for a colour the
  palette lacks, that every chip slot is either filled or silent, that the
  search narrows and empties the table, that the layout records and re-runs for
  the reading, and that the switch is inert in the summons view. It runs inside
  `_GuardPhase` because it writes the player's perspective and search text.
  **29 phases**, green headless.
- 69 further tests offline: `ByGroup`'s own projection beside `ByRecipient`'s
  and a check that the two always agree, the search filter in this reading,
  every cell and chip slot, the layout's rect, row height, footer and caption
  strip, the chip columns' widths totalling 100 and their indices matching the
  click handler, every caster-only control stepping aside, the preset-index
  contract, the normalizer's return value, and a new `tests/test_palette_keys.py`
  reading both sides of the colour lookup. **1870 tests** in total.
- 37 further tests for the display layer, all offline: the perspective switch
  including that the summons view remembers it without applying it, every
  cell's text, the three tones, the counts that appear only where they carry
  information, four out-of-range rows drawing nothing rather than the literal
  text "nil", and a check that every Lua name the new list declares exists in
  the module. **1780 tests** in total.
- 16 tests for the projection, all offline: the projection's portrait order, the party-wide
  fan-out, repeat collapsing, a partly satisfiable row reporting "2 of 3" with
  its reason, two repeats off two casters listing both sources once, the
  shortest repeat's duration being the one reported, a request for somebody
  outside the party belonging to nobody, and five argument shapes that answer
  nil rather than rendering an empty plan. **1743 tests** in total.

## v1.12.7 (2026-11-01) — let go and it lets go

A defect the press feedback shipped with one day earlier, and the installer
finally letting go of a requirement it never really had. No save schema
change, no shipped asset byte changes, and nothing about casting moves.

### Fixed
- **A pressed button stayed bright after you let go** (#105). Reported from a
  live playthrough one day after the press feedback shipped: *"er bleibt nach
  dem loslassen hell, das ist nicht so geil."* The engine's per-button hold
  counter keeps its last value after the button is released, so reading
  "counter above zero" as "being held" left the loud frame on until something
  else repainted. Zach Hopkins' Redux hit this first and dropped its pressed
  look over it; thanks for the finding.

  What counts now is movement, not the value: a counter that changed since the
  previous frame means the button is being held, and one standing still keeps
  the look for 150 ms after its last change. A counter that drops to zero is a
  release and ends it at once, with no grace at all.

  That grace is deliberate, because a real mouse press cannot be staged
  headlessly and so whether the counter climbs through a hold or jumps once
  and freezes is not established. If it climbs, every frame re-arms the grace
  and the look lasts exactly as long as the hold. If it freezes, the look is a
  brief flash on press instead. Either way it ends, which was the defect. A
  button first seen with a non-zero counter is never held either, so opening
  the panel cannot light something nobody touched.

### Changed
- **BuffBot installs without the LuaJIT loader** (#106). The main component
  used to refuse, and the reason it printed was wrong: the `goto` statements
  it blamed are ordinary Lua 5.2, which EEex's own interpreter runs. With the
  bitwise calls going through helpers that fall back to EEex's own natives,
  the only thing the loader still buys is file access -- so the component now
  installs and names what is unavailable instead of turning the player away.

  Without it: no preset export or import, no log files, the file-backed parts
  of the in-game test suite are skipped, and the panel shows English whatever
  language was chosen. Everything that casts works. The LuaJIT component stays
  and is still what we recommend; it is simply no longer a gate.

  The refusal string is deleted rather than left unused, because a message
  saying BuffBot requires LuaJIT would be wrong the moment it appeared again.
  Two of the in-game suite's file helpers that only worked by accident -- they
  were reached exclusively through a guarded caller -- now check for
  themselves.

### Changed
- **The bitwise calls no longer need LuaJIT** (#106, first half). `bit` is
  LuaJIT's library, and 28 `bit.*` calls across the scanner, classifier,
  executor and fast-forward guard were what stopped BuffBot loading on an
  EEex install without the LuaJIT loader -- not the `goto` statements the
  installer blamed, which are ordinary Lua 5.2 and which Zach Hopkins' Redux
  has 39 of while installing on plain EEex. `BfBotCor.lua` now resolves four
  helpers once at load: to `bit` where it exists, to the loader's own
  `EEex_BAnd` / `EEex_BOr` / `EEex_BNot` where it does not, with a
  multiplication fallback for the byte-aligned shifts. Those natives are
  present in both EEex 1.2.0's and 1.3.1's `InfinityLoaderDLL.dll`.

  The helpers fold over every operand rather than taking two, because the
  item usability check ANDs a class, race, ethic and moral mask in one call
  and the first version of this change kept only the first two -- which let a
  restricted item through, and which the item tests caught.

  Nothing changes for a player yet: the installer still requires LuaJIT. The
  file-access half of #106 -- export/import, the logs and the embedded
  language catalog -- comes next.

### Lab
- The full automated suite passes **1717 tests**, 41 of them new: both
  resolution paths are driven through the real resolver in `BfBotCor.lua`,
  including the four-operand fold, the shift fallback agreeing with LuaJIT
  across every byte-aligned count, and a guard that no shipped module calls
  `bit.*` directly again.

### Lab
- The full automated suite passes **1727 tests**, 51 of them new for this
  release: the held-counter rule is driven as a sequence of (clock, counter)
  readings so a frozen counter, a counter dropping to zero, a button first
  seen mid-press and two buttons not sharing one press are each pinned, and
  both bitwise resolution paths run through the real resolver in
  `BfBotCor.lua`. The four installer tests that drove the old LuaJIT gate end
  to end through real WeiDU are inverted rather than dropped, so installing
  without the loader is proved the way refusing used to be. The in-game suite
  is green headless on BG2:EE 2.7.3.0 + EEex v1.3.1: all 28 phases pass,
  0 failures.
- Not checked in game: the pressed look under a real finger. A mouse press
  cannot be staged headlessly, which is why the fix is built to be correct
  whether the counter climbs through a hold or freezes at once — but which of
  those the engine actually does is still unmeasured. Also unchecked:
  installing on an EEex without the LuaJIT loader in a real game. The
  installer tests exercise that path through WeiDU against a synthetic game,
  and no BuffBot lab runs on EEex's own Lua.

## v1.12.6 (2026-11-01) — the guard asks the game now

One defect from the live playthrough, and a second one found while fixing it
that was larger: fast-forward refused to run on an older EEex, and the modal
guard it was refusing on behalf of had been looking for menus that do not
exist. No save schema change, no shipped asset byte changes, and nothing about
casting moves.

### Fixed
- **Fast-forward refused to run on an older EEex, and its modal guard was
  mostly looking for menus that do not exist** (#104). Reported from a live
  playthrough on an EEex 1.2.0 game: the speed-up did nothing. It was
  refusing on purpose. The guard asked `EngineGlobals.popupActive()` whether
  a modal window was open, and EEex binds that only from 1.3.1 -- it is one
  of eleven bindings 1.3.1 adds over 1.2.0 -- so on the older install the
  check was skipped and the private runtime tail for that game blocked the
  feature rather than accelerate a live playthrough unguarded.

  The way out was not to name more menus. Walking the running game's own menu
  list showed the eight names the guard held could not be the modal set:
  BG2:EE declares **51** modal menus, `STORE` and `LOAD_SCREEN` are no menu's
  name at all and so could never match anything, and `WORLD_DIALOG` and
  `WORLD_DIALOG_CONFIRM` are not modal. Four of the eight did real work. The
  engine's options, character-record, level-up, journal and death screens were
  all missing, and so was EEex's own Options menu -- a modal that arrived with
  a mod, which no list written in BuffBot could have known about.

  So the guard now asks the UI instead of remembering. It reads every menu the
  engine holds, keeps the ones that declare themselves modal, adds the
  non-modal screens that take the world away anyway by name prefix -- `STORE`,
  `WORLD_DIALOG`, `LOAD`, `SAVE`, matched against the UI's own names because
  BG:EE, BG2:EE and IWD:EE spell them differently -- and refuses while any of
  them is on the stack. On the reference install that is 66 names rather than
  eight. The list is read once per UI and re-read whenever the engine reports
  a different number of menus or a game ends, so a mod's modal and a UI reload
  both land. An unreadable list refuses, because an unreadable list and an
  empty one look the same and the empty one would accelerate unguarded.

  `popupActive` is still asked where EEex binds it. It is no longer the guard,
  and it never was the stronger answer: with the character record open it
  returns false while the walk finds `CHARACTER` on the stack. It can only add
  refusals, so a build that has it keeps the second opinion.

  **What a player sees:** on EEex 1.2.0 and newer, fast-forward works. On
  every EEex, it now stops for the options screens, the record screen, a
  level-up, the journal, a shop and a mod's own dialogs, where before it ran
  straight through them.

### Lab
- **The menu set was read off the engine, not reasoned about**
  (`tools/lab_modal_menus.py`, `tools/probe_modal_menus.lua`, headless lab on
  BG2:EE 2.7.3.0 + EEex v1.3.1, save "BuffBot Clean Baseline"). The probe
  walks `EngineGlobals.menus` and reports what the running UI calls modal:
  151 menus, 51 of them modal. Of the eight names the old guard held, two
  resolved to no menu and two to non-modal ones.
- The equivalence that justified dropping `popupActive` was measured, not
  assumed. A quiet world screen proves nothing -- both answers are "no" there
  -- so the probe pushes a real modal and reads both. With `POPUP_TWOBUTTON`
  or `OPTIONS_GAMEPLAY` up, both say yes. With the character record up,
  `popupActive` says **false** while the walk finds `CHARACTER`: the walk is
  the stronger guard, not a substitute for a better one.
- The shipped guard itself was then run against the real engine rather than a
  test stub: `BfBot.Fast.Safe` permits a quiet world screen, refuses with
  `menu` while each of three modals is up, and permits again once popped --
  and gives exactly those answers with `popupActive` removed, which is the
  state EEex 1.2.0 leaves it in. That is the #104 claim, checked.
- Reading 151 menus costs ~900us, which is why it happens once per UI and not
  once per check; the per-check sweep over 66 cached names did not register on
  the clock. Both only while a run is live.
- Which EEex binds what was read from the loader's own binding databases
  rather than release notes: 1.2.0 defines 302 bindings and 1.3.1 defines 313,
  the eleven new ones include `popupActive`, 1.2.0 drops none, and `menus`,
  `numMenus` and `uiIsMenuOnStack` -- everything the walk needs -- are present
  on both. EEex 1.2.0's own `EEex_Menu.lua` already walks the list the same
  way.
- Not checked in game: BG:EE/SoD and IWD:EE, whose UI files name their screens
  differently. Deriving the names at runtime is what is meant to absorb that,
  and the prefix list is written against the UI's own names for the same
  reason, but only BG2:EE was walked. Also unchecked on a real EEex 1.2.0
  install -- there is no 1.2.0 lab, so the older build was reproduced by
  taking `popupActive` away on 1.3.1, which is what 1.2.0 lacks, and the
  binding diff is the evidence that nothing else it needs is missing.
- The full automated suite passes **1676 tests**, 45 of them new for this
  change: every menu the UI calls modal stops a run, the world UI menus that
  are always on the stack do not, a modal added while the game runs is picked
  up, a menu that stops being modal stops blocking, the list is read once per
  UI, a new game does not inherit the previous one's list, nine ways of
  failing to read the list all refuse, and the whole guard still refuses on a
  modal with `popupActive` absent. The in-game suite is green headless in the
  same lab: all 28 phases pass, 0 failures.

## v1.12.5 (2026-10-30) — a button that answers when you press it

One finding from the live playthrough, and one regression found while fixing
it, both about the panel rather than what it casts: the footer buttons never
showed that they had been pressed, and v1.12.4's colour-scheme rename left an
install that had never chosen a scheme opening on the wrong parchment. No save
schema change, no shipped asset byte changes, and nothing about casting moves.

### Changed
- **A button you press now looks pressed** (#103). Reported from a live
  playthrough: *"es wäre schön, wenn alle Buttons ein bisschen mehr
  responsive wären, so ein bisschen wie die Buttons oben... da geht der
  Button so rein. Da gibt es so einen Outline und sowas."* The tabs he
  compared them against force the loud selected frame; the footer buttons
  declared no frame at all and left the states to the engine, which drew
  Pecca's pressed frame — a picture that differs from the resting one by at
  most 62 of 255 on the default skin, against the selected frame's 207 and
  its bright outline. The press was there all along and too quiet to see.

  Every plate, tab and cast button now decides its own frame, and a held one
  draws the loud frame with the outline. Which button is held comes from the
  engine's own per-button counter (`framesHeld`), read through
  `BfBot.UI._IsHeld`; the `.menu` DSL has nothing that says it, which is why
  this had to move into Lua. Without Pecca's art the engine's own button BAM
  is in use and a held button draws its second frame, exactly as before.

  Deciding the frame takes the state machine off the engine, so the panel
  now owns every state it shows. That is two — held and resting. The
  engine's disabled frame is not one of them because the engine never drew
  it here: a footer button whose `clickable` is false keeps its normal plate
  and greys only its caption, which is BuffBot's own doing. The open tab
  still outranks a press, so pressing the tab you are already on changes
  nothing.

### Fixed
- **An install that had never picked a colour scheme opened on the wrong
  one.** v1.12.4 moved every scheme's name onto the art it describes and
  moved the active-palette pointer with it, but the INI fallback kept naming
  `bg2_light` -- which after the rename is the blue-teal set, not the warm
  parchment it used to be. A player who had never touched the Color Scheme
  radio therefore got a blue-teal panel on the next launch, which is the one
  thing v1.12.4's notes promised would not happen. A saved choice was never
  affected; only the absence of one was. The default is named once now, as
  `BfBot.Theme.DEFAULT_PALETTE`, and both the pointer and the fallback read
  it, so the two cannot drift apart again.

### Lab
- **The press was measured, not assumed** (`tools/lab_press_state.py`,
  `tools/probe_press_state.lua`, headless lab on BG2:EE 2.7.3.0 + EEex
  v1.3.1, save "BuffBot Clean Baseline"). A real mouse press cannot be
  staged — nothing in EEex synthesises one — so the probe makes `_IsHeld`
  answer "held" and photographs the panel, which exercises the whole path
  except the counter itself. Each button is compared inside its own
  rectangle against two shots of an unchanged screen, because a whole-screen
  diff of a running game is mostly animation; that floor came out at 0.
  Held, against resting: Add Spell/Item 242 of 255 across 29.5% of its
  pixels, Cast All 244 / 21.0%, Close 241 / 31.9%, a closed character tab
  240 / 19.4%, a closed preset tab 240 / 19.4%. The open character tab
  changed by 0, which is the point — it already wore that frame.
- The same lab ruled the simpler route out first: writing `item.frame` or
  `item.sequence` onto a live button from Lua changes **nothing** on screen
  (0 of 255, 0 pixels), even from a before-render listener. The engine takes
  the frame from the `.menu` expression, not from the field, which is why
  all 74 chrome buttons had to declare one.
- Asking the engine costs 2.7µs per button per rendered frame, 200µs for all
  74 — and only while the panel is open.
- The full automated suite passes **1631 tests**, fifteen of them new for
  this release and two retired with the design they described: every chrome
  button is checked to pass its own name to the frame helper, the frame a
  resting, held and open button draws is pinned for both the Pecca and the
  engine-art case, six stub cases cover a button the engine cannot answer for
  at all, and one guard holds the default palette to a single name so the
  pointer and the INI fallback cannot drift apart again. With those in place
  the in-game suite is green headless in the same lab: all 28 phases pass,
  0 failures. That run was taken on this release's Lua before the version
  string was stamped, which is the only line that differs from the tag and
  one the suite prints in its banner rather than asserting.
- Not checked in game: a real mouse press. Nothing in EEex synthesises one, so
  the lab verified the whole path by making the held check answer "held", and
  that the engine's counter rises above 0 under an actual finger is the one
  step only a hand can confirm. A disabled footer button is likewise
  unverified under this change, because the engine was measured not to draw a
  disabled plate here in the first place.

## v1.12.4 (2026-10-29) — the right names, and room to breathe

Two findings from one live playthrough, both about the panel rather than what
it casts: every colour scheme was named after the wrong game, and the footer
huddled in the middle of a panel it had room to spread across. No save schema
change, no shipped asset byte changes, and nothing about casting moves.

### Fixed
- **Every colour scheme carried the wrong game's name** (#102). Reported from
  a live playthrough: the scheme called Siege of Dragonspear gave the panel
  blue-teal leather, and the one called Baldur's Gate gave it red. All three
  names were on the wrong art, and had been since the first theme release.

  The three parchments are the games' own book covers, which is how the
  mapping is settled: BG1 is brown tooled leather with brass hinges, BG2 is
  blue-teal leather in a gold frame, SoD is black and red. So BG1 takes the
  warm parchment the panel has always worn by default, BG2 the blue-teal set
  (`BFBOTBG2`/`BFBOTFR2`), SoD the red one (`BFBOTBG3`/`BFBOTFR3`), each with
  the matching chrome skin — warm stone, cold steel, red marble.

  No shipped asset byte changes and a saved `[BuffBot]Theme` keeps working;
  it now renders the game it names. The default still opens on the warm
  parchment every install has shown since v1.0 — that art is BG1's, so the
  default moved with it rather than turning every existing panel blue-teal.

  **What a player sees:** the look stays, the name under it changes. If you
  never touched the Color Scheme radio, your panel is the same parchment it
  always was, but the radio now reads Baldur's Gate where it read Baldur's
  Gate II. Nothing moved; the label you never picked did. If you *had* picked
  a scheme, it keeps your choice and finally shows that game's colours.

  The old names had been copied into six places, so each accent's text
  colours, parchment pages and chrome skin are now pinned together and a
  comment at the mapping says where the names come from. They do **not** come
  from the engine's UI art: the in-game side panel `GUIWLSP` runs the other
  way round (BG:EE's is blue slate, BG2:EE's is tan), and deriving the mapping
  from engine resources is what got it wrong twice.

### Changed
- **The footer uses the panel instead of huddling in the middle of it.**
  Reported from a live playthrough: *"jetzt aktuell ist alles so crammed in
  der Mitte und ich finde das nicht mehr so übersichtlich"* — the buttons
  should sit further apart, grouped so that what belongs together looks like
  it does. The footer bar was capped at 980px and centred, so on a 2048px
  panel four sparse rows sat in a 980px island under a spell table using the
  full width, and inside each row the groups were a flat 28px apart however
  wide the panel grew — too little to read as groups at all. The bar now
  takes the table's width, and the room a row does not need is shared out:
  each seam between two groups takes a full share, each of the two outer
  margins half a share, so the groups separate as the panel grows and
  nothing ends up flush against the parchment. A share is capped at 22% of
  the bar, because an uncapped one opens a canyon between the only two
  groups of a short row; past the cap the leftover returns to the margins
  and the run stays centred. At the 550px minimum nothing changes: there is
  no room to share, and the seam falls back to its old 28px.

### Lab
- **The footer was judged on real shots, not a schematic**
  (`tools/lab_screenshots.py`, hidden lab on BG2:EE 2.7.3.0 + EEex v1.3.1,
  2560×1440, panel 2048×1152, save "BuffBot Clean Baseline"). Each footer
  row was captured under this change and under v1.12.3 for the same panel, so
  the comparison is one variable wide, and the maintainer signed the result
  off from those shots.
  The three colour schemes were captured the same way, each with its chrome,
  which is how the swapped names were confirmed to be only names: the art in
  every shot is byte-identical to v1.12.3's.
- Measured seams on that panel, read off the layout rather than the image:
  on 2048px the add and cast rows separate their two groups by 446px where
  they had 28, and the edit row its three by 416px each. At the 550px minimum
  every one of them is 28px again, and the controls inside a group stay 6px
  apart at every size.
- The full automated suite passes **1618 tests**, one of them new for this
  release and written because the lab caught what the offline suite could not:
  the in-game Theming phase pins one palette's title colour by its literal
  value, and the rename moved that colour to another palette. The phase failed
  headless while all 1617 offline tests were green, so an offline test now
  reads `BfBotTst.lua` and holds the two together, whatever the names are next
  time. With the phase corrected the in-game suite is green headless in the
  same lab: all 28 phases pass, 0 failures.
- Not checked in game: switching the colour scheme while the panel is already
  open — every shot was taken on a panel built under its own theme, and a
  repaint in place is a separate case — and the footer at the 550px minimum,
  where the fallback to the old 28px seam is the layout's own arithmetic
  rather than something measured on screen.

## v1.12.3 (2026-10-29) — a friendly mage is not a summon

One detection defect, reported from a live BG2 game: the Summons view handed
the player a quest NPC's spellbook. The filter knew whether a creature was
alive, outside the party, friendly and able to cast — but never whether
anybody in the party had conjured it.

### Fixed
- **BuffBot offered a friendly NPC's spellbook as if he were a summon.**
  Reported from a live BG2 game in the Underdark: standing next to Vithal, the
  quest mage of the elemental-portal errand, the Summons view listed him as a
  caster and cast his spells — Time Stop among them — for a party that cannot
  command him anywhere else in the game. The detection filter asked four
  questions (alive, not in the party, allied EA 2–30, at least one castable
  spell) and never the one that separates a summon from an ally: did anybody
  in the party conjure this creature? Vithal answers all four the same way a
  Planetar does. So does a charmed or dominated enemy, whose EA CHARMED(6) and
  CONTROLLED(5) sit inside the same band. The sweep now requires an engine
  linkage as well: a clone's `m_nCopyParent` / `m_bInCopy`, or the engine's own
  SUMMONED_BY object (`m_lSummonedBy.m_Instance`), with EEex's marshalled
  summoner UUID as the save/load fallback — and the owner chain has to reach a
  party member, so a Simulacrum's Planetar still counts while an elemental
  Vithal summoned for himself does not. Where the link cannot be resolved at
  all (summoner dead, or an engine build that does not expose the fields) the
  creature is kept: the filter never hides the player's own summons to make a
  point. A sprite that was conjured moments ago has not had its linkage set
  yet, so the mid-run late-join path retries such a verdict within its budget
  instead of dropping the summon.

### Lab
- **The linkage was measured, not assumed** (`tools/lab_summon_origin.py`,
  headless lab on 2.7.3.0 + EEex 1.3.1, save "BuffBot Clean Baseline"). The
  probe casts a summoning spell it discovers in the game's own resources and
  then spawns the SAME creature file with `CreateCreatureObject`, so the only
  difference left between the two is the summoning itself. `wizeye.CRE` from
  SPWI425: summoned → `m_lSummonedBy.m_Instance` = the caster's object id,
  EEex's UDAux summoner UUID set, owner chain resolves to a portrait slot,
  accepted as a caster. The same file created → `m_Instance` **-1** (not 0,
  which is what the first draft expected), no UUID, rejected. Both sit at EA 4
  with portrait index -1, which is precisely why the EA band could not tell
  them apart. Party members read -1 as well, so a PC is never mistaken for
  something conjured. Not separately exercised: an item charge or an HLA as
  the summoning source (all opcode 67, the same engine path), and surviving a
  save/load, where the UUID is the fallback.
- The full automated suite passes **1595 tests**, 16 of them new for this
  filter, and the in-game suite is green headless in the same lab: all 28
  phases pass, including two new cases that read the linkage off a live party
  leader — the one thing a stubbed test cannot show.
- Not checked in game: an item charge or an HLA as the summoning source, and a
  save/load with a summon standing in the area.

## v1.12.2 (2026-10-29) — the way out of the Summons view

One layout defect, reported from a live game as a panel in which switching
between Summons and Party worked once and then not again, character tabs that
did not react, and row labels that did not stay the same while buttons were
pressed. All of it follows from a single control in the wrong place, and none
of it depends on the EEex version.

### Fixed
- **The view toggle sat under the summon row's own controls, so the panel
  could not leave the Summons view.** The character row is shared by both
  views: the summon tabs, the paging cluster and the full-width
  "No allied summons detected" label are all placed inside `rowW`, which is
  the row's width *minus* the toggle's own slot. v1.11.0 pinned the toggle to
  that slot at the right edge and nothing could reach it. v1.12.0 moved it
  left, snug against the last character name, straight in among the controls
  the other view enables. On a 1075×621 panel the label then covered 81 of the
  toggle's 100 px with a party of five and all 100 px with a party of one to
  four, with the paging buttons on top as well — a six-character party was the
  only one that pushed the toggle back to the right, which is why a full-party
  lab never saw it. Every other symptom follows: the character tabs are gated
  on the party view and about twenty handlers return early in the Summons
  view, so a panel that cannot switch back looks dead throughout, and two
  enabled text items in one rectangle is also why the row's caption changed
  under the mouse. The toggle keeps its reserved slot again.
- **Tab areas went stale when the party or the preset list changed size.**
  Tab widths are sized for the tabs that exist and a slot past the count is
  parked on the last real tab, but `_Layout` ran only on open, drag and
  resize. A companion who joined while the panel was open got a tab still
  parked on the previous last one — two live tabs stacked, the lower one
  unclickable. The refresh now notices a changed count and lays the rows out
  again.

### Testing
- The full automated suite passes **1579 tests**. New: the view toggle is
  checked against every item of both views' tabs at five panel sizes and ten
  party/preset counts, the summon tabs against their paging cluster, and a
  party or preset list that changes size after the layout must come back with
  tab areas that do not stack. 37 of the 50 toggle cases fail against v1.12.1.
- In game, BG2:EE 2.7.3.0 with EEex v1.3.1: the in-game suite passes all 28
  phases, and the new `tools/lab/lab_rowprobe.lua` measures the row in the
  running engine and round-trips the switches that live in it. It reports
  `coversToggle=none` with this release and `coversToggle=bbS1,bbSEmpty` with
  v1.12.1's module reloaded into the same session, so the check can fail.
- Not checked in game: a click on the toggle itself. The probe calls
  `ToggleView` directly, which proves the function and the geometry but not
  the engine's hit testing; and the six dialogs, whose controls have fixed
  areas.

Everything else is as in v1.12.1.

## v1.12.1 (2026-10-27) — the panel's controls, where they belong

Three layout defects, all found after v1.12.0 went out and all reported from
a live game as controls sitting in the wrong place, overlapping, and not
reacting to a click. None of them depends on the EEex version.

### Fixed
- **Captions stayed their own size while their plates shrank.** A footer row
  that does not fit narrows every plate in it by one factor, but the captions
  are separate items drawn at the font's own size and centred, so they kept
  their width. At the 550px minimum "Down" printed across "Up" and "Sort",
  "Order: Manual" and "Quick Cast: Suspended" ran past their plates, and
  "Delete Preset" was cut off by the panel edge — and a click landed on
  whatever plate was really under the text, which is the neighbour or nothing.
  Each caption now takes the share of its size that its plate kept, down to a
  floor of six points. The scale lives in the per-render listener, because
  that listener rewrites every item's point size immediately before it is
  drawn: a scaled point written anywhere else survives exactly one frame.
- **Reserved tab slots left the panel.** The character and preset rows size
  themselves to the tabs that exist but place all six and all eight slots,
  since an unfilled slot is only disabled, not removed. Sized for two and
  placed for eight, the spare slots marched off the parchment — on a
  1075×621 panel with five presets, slots 7 and 8 sat at x 1148..1491 while
  the panel ended at 1175: outside it, under the frame, over whatever stands
  beside the panel. v1.11.0 divided the row by the fixed six slots and never
  did this; v1.12.0 divided by the visible count without carrying that into
  the placing. A slot past the count is now parked on the last real tab.
- **The quick-preset menu left its captions behind.** It opens wherever the
  mouse is and moved its eight rows, but not the labels that carry their
  text, so those kept the area the `.menu` gives them while the buttons
  travelled. Both go through the same pairing the main panel uses now.

### Testing
- The full automated suite passes **1520 tests**. New: `tests/test_panel_geometry.py`
  runs the real `_Layout` at five panel sizes and four party/preset counts and
  checks that no control leaves the panel, that nothing in a row overlaps, that
  the footer rows do not grow into each other, that every caption is moved by
  whatever moves its control, and that the scale a row reports is exactly what
  its plate lost. Ten of its checks fail against v1.12.0. Seven more drive the
  caption scale through the real render path — register the listeners, draw the
  item, read the point — over scaling, restoring full size when the panel grows
  again, the six-point floor, the text-size preference, and a factor that makes
  no sense.
- **Lab check, BG2:EE 2.7.3.0 with EEex v1.3.1** (quiet dev lab): the panel
  shot at 1075×621 and at the 550×350 minimum, before and after. The three
  footer rows and both tab rows sit inside the panel at both sizes, and every
  caption is inside its own plate. `tools/lab_screenshots.py` grew a
  `--font-size` flag for it, and the shot receipt now reports each caption's
  scale beside its plate width.
- Not checked in game: the six dialogs, whose controls have fixed areas in the
  `.menu` and are not covered by the footer's scaling, and the tab rows with
  six long character names on a narrow panel.

## v1.12.0 (2026-10-27) — Icewind Dale, Pecca's chrome and the shared plan model

### Added
- **Icewind Dale: Enhanced Edition support.** Both installer components accept IWD:EE (`GAME_IS ~bgee bg2ee eet iwdee~`), and the installer's wrong-game message names it in all nine languages. Nothing in the scan, classifier or casting paths needed IWD-specific code; what did differ is listed under Fixed. See the README's [Icewind Dale section](README.md#icewind-dale-enhanced-edition) for what was tested.
- **A preset can order its own casts, if you ask it to.** Each party preset now carries a cast-order toggle beside Up / Down / Sort: *Order: Manual*, the default and what every preset has done until now, or *Order: Duration*, which casts the longest-lasting buffs first so a sixty-turn Stoneskin is not spent waiting behind a five-round Blur. Locked rows keep their place, equal durations keep the order you gave them, and the toggle follows the preset index across the whole party — the same contract Quick Cast has, because "Pre-Battle" has to mean one thing in one party. It is a view, not a sort: nothing writes your priorities back, so switching it off hands your own order straight back, and Up, Down and Sort grey out while it is on rather than editing an order the preset is not using. The spell list shows the order the cast will actually run in, and both party queue builders rank through the same `BfBot.Persist.OrderByDuration`, so what the list shows and what the party casts can never drift apart. Presets saved before this exist keep working untouched — off is stored as absence, so there is no migration. The Summons view is unaffected.
- **The shared plan model** — the allocation layer both panel views will sit on, ported from Zach Hopkins' BuffBot Redux with thanks (#81, step 2). A *request* says what a recipient should receive; it names no sprite, no object ID and no reserved spell use, so every preview and every run plans a fresh snapshot of the live party. The caster view reads those requests grouped by who casts them, the recipient view (step 3) by who receives them — one plan, two projections, so an edit in either place is the same edit. **Nothing in the panel changes yet**: this release only adds the layer and its tests.
- **The allocator picks the better caster.** When two party members know the same buff, the longer duration wins, then the higher caster level, then a stable key so the same plan comes out the same way twice. A variant's own duration counts, not the opcode-214 wrapper's (#82). If serving one recipient greedily would leave another request with no caster at all, the earlier recipient is moved to its second choice instead of the later request failing.
- **Resource pools are honest about spontaneous casters.** A sorcerer with four level-3 spells and two level-3 slots has two casts, not eight: every spell of one level shares a pool, and a pool's capacity is the smallest count its sources report, never their sum. Shamans share on the priest side. Prepared casters and innates spend the specific memorized resource, each inventory copy of an item carries its own charges, and every live summon copy keeps its own uses even though the saved preference is shared.
- **Radial party delivery is recognized.** Chant, Protection from Evil 10' and the other prayers whose ability says "caster" while their projectile covers a 10-foot area are now read from `PROJECTL.IDS` and the PRO header, so one cast is planned instead of one per party member. The targeting flags the per-caster view uses are deliberately unchanged; only the plan model reads the new `radialParty` flag. An unreadable projectile fails closed to an ordinary self-cast.
- **Migration from the per-character presets**, which keeps the caster lock, the variant, the repeat count, the target unlock and the player's own priority. A repeat of three reserves three uses while the panel still shows one row. The old presets are read, never consumed, so a half-finished schema move loses nothing. A configured spell the character no longer knows, or a recipient who left the party, refuses the migration by name rather than quietly producing a shorter plan.
- Scan rows now carry `casterLevel`, which the plan model needs to prefer the stronger caster.
- **Re-cast buffs that are nearly over instead of skipping them.** A long buff that survives a rest with a tiny remainder was treated as "already active" and never renewed. BuffBot now reads how much of a running buff is actually left and casts it again when that is below a threshold. (#84)
- **"Refresh buffs that are nearly over"** in EEex options: off by default, or under 1 minute, 5 minutes, or 1 hour left. The threshold applies to every path that starts a run. `baldur.ini` takes any value in seconds under `[BuffBot] RefreshBelow`; the list offers the common ones.
- **An active-buff toggle in the panel**, beside the status line: *Active: Skip* (default), *Active: Refresh Low*, *Active: Force All*. It belongs to the run, not to a preset: nothing is written to the save, and a game restart returns to Skip.
- **Force All is an unconditional override.** It is independent of the threshold — it works with the option off, ignores whatever value is configured, and also re-casts buffs that never expire, which no time threshold can reach. Wasted spell slots are accepted deliberately: a vanilla Stoneskin runs twelve hours, long buffs routinely survive a rest, and re-casting one or two unnecessarily beats guessing wrong. There is no confirmation prompt and no heuristic that softens it. Every other precondition stays in force: a dead caster or target, a spent slot, a missing variant, an interactive item and a live Project Image still refuse the cast.
- Skip and refresh decisions now name the remaining lifetime in `buffbot_exec.log`, so "why was this skipped" is answerable from the log.
- The toggle also applies to the 2x/4x fast-forward runs added in v1.11.0: simulation speed changes how long a run takes, never which buffs it skips.
- The policy lives in `BfBot.Exec`, not in the panel, so `BfBot.Exec.SetForceMode(2)` works from the console without opening BuffBot — and the panel rebuild in #81 only has to re-place one button.
- **Every route that starts a run carries the selection.** Buffing after a rest is the case this was reported for, and the panel keeps showing *Active: Force All* while it is set, so a run started with the panel shut means what the panel says. The Cast buttons and the actionbar gear's preset menu all go through one entry point; only a raw console queue runs on the `RefreshBelow` option alone.
- `buffbot_exec.log` now uses the same `1h 6m` / `5m 0s` scale as the panel's Dur column. It used to print flat minutes, so a log line reading `threshold 60m 0s` sat next to an option labelled *Under 1 hour left* and looked like a different number.

### Deliberately not ported
- **The fork's automatic reordering heuristics.** Its smart/long order engine reorders casts by measured retained duration, on its own. The standing decision here is that the player's order is respected unless they say otherwise, so what shipped instead is the opt-in toggle above: off for every preset, longest-duration-first when switched on, and never written back over the player's own order.
- **A second save subtree.** The fork keeps `BuffBotParty` beside `BuffBot`; two stores mean two truths for one buff, and the player has to learn which screen owns which setting. The requests will live in the existing subtree at schema v11 (the next step).
- **Player-facing prose inside the planner.** Rejections come back as the plain identifiers in `BfBot.Plan.REASON`, so the wording is written and reviewed where the player reads it rather than buried in the allocator.

### Changed
- **Captions moved off the buttons.** `STONESML`, the engine's button typeface, has no lower case, and `ITEM_BUTTON` ignores a button's own point size — so every caption in BuffBot read `ADD SPELL/ITEM` at a fixed size, whatever the font-size preference said. Each of the 78 captions now lives in a paired `<name>_t` label in the NORMAL face, which `_Layout` keeps on the button's own area. The two status toggles that have to stay text items (only a text item takes an `action` together with `text color lua`) gained a `<name>_b` plate drawn underneath, so they wear the same chrome as the rest instead of a pale `rectangle 5` chip. The Reset button in the title bar got the same treatment.
- **The footer is one toolbar, centred.** Its four rows used to pin their groups to the panel's two edges, which looked deliberate at the 550px minimum and fell apart as the panel grew: three buttons at the far left, two at the far right, and a hand's width of empty parchment between them. Each row is now a single centred run of groups. The widths are the captions' natural sizes, which add up to more than the minimum can hold, so a row that does not fit shrinks every width in it by the same factor — crowded captions at the minimum are accepted, controls growing into each other are not. The active-buff toggle is centred with them instead of hanging alone at the right.
- **Footer buttons grey out instead of disappearing.** Remove, Repeat, Enable, Target, Up, Down, Sort, Delete Preset and Stop were hidden whenever they could not be used, which left holes in the bar and moved their neighbours around as the selection changed. They now stay in place and grey out through `clickable lua`, with the caption dimming alongside the plate. `enabled` is left to decide only whether a control belongs on screen at all — the wrong view, or the variant row standing in for the normal one.
- **The target picker shows the party greyed while targeting is locked.** Locked is the default for every entry, so the dialog opened holding a header and two buttons in 400 pixels of parchment. Self, All Party and the six member rows are now shown unavailable, which is also what "Unlock Targeting" then refers to. Their checkboxes are the same art the spell list uses, with the greyed tick for the locked state, and the member rows lost their pale chips.
- **The panel's buttons, tabs and scrollbars now use Pecca's art instead of the engine's carved stone** (#81, the half of step 1 that was missing). The art shipped in the previous release but nothing drew it: all 80 buttons still named `GUIOSTUL` and every list still scrolled with `GUISCRC`. Eighty buttons now ask a helper which plate to draw — the wide plate for a captioned button, the tab plate for the character, summon and preset tabs, the broader plate behind Cast and Cast Character — and all four lists scroll with the themed bar. Each piece has one cycle per skin, so the chrome follows the theme the way the parchment and checkboxes already did.
- A tab's "this one is open" frame comes from the art in use: Pecca's tab marks it with the skin's accent outline, the game's own button (stone `GUIOSTUL`, or IWD:EE's `GUIBUTMT`) with its pressed frame. Nothing hard-codes either number. Plain buttons no longer force a frame at all, so the engine keeps running their hover and press states.
- The chrome art is checked for separately from the row art (checkboxes, lock glyph). A partial install degrades per group instead of all at once, and a missing piece turns the whole chrome set off rather than mixing Pecca's tabs with stone buttons — half a theme reads as a broken install. Without the art, or on an engine with no resource lookup at all, every button falls back to the game's own button art: the stone `GUIOSTUL`, or `GUIBUTMT` on IWD:EE.
- Draw the panel frame with Pecca's thin rail and corner wedges instead of the generated leather border. The frame is the same 9-slice: corner at its native size, a slice of the rail stretched along each edge, so it still fits any panel size and resolution. It now draws on top of the parchment rather than behind it, because a thin frame with a transparent middle no longer needs to hide under it, and that keeps the whole corner visible. All eight panels follow, including the quick-preset menu. The corner pieces are two per skin — `BFBCORN` frame 0 is the top corner, frame 1 the bottom one — and the rails are cropped to the four-pixel line inside their ten-pixel strips, so the line meets the corner's own edge instead of running six pixels below it and leaving the corner open.
- **Repeat counts now repeat buffs under Force All.** Every repeat attempt goes through the active-buff check, so before this a `Repeat: 2` buff cast once and skipped the rest. With Force All the active check is off and the configured count is used in full. Each attempt still consumes a spell slot or charge. Skip and Refresh Low are unaffected.
- No save-schema version change. Existing presets, including repeat counts and summon presets, remain compatible, and the cast-order toggle above is stored as absence while it is off.

### Removed
- **F12 preset innates.** BuffBot no longer gives each party member a special ability per preset. They caused too many problems. On 2.7.3.0 with EEex v1.3.1 they were not granted after loading a save, because the party loads before its members take their portrait slots (verified on BG2:EE save loads and on IWD:EE new games and loads). The generated spells required a character level equal to the preset number, so preset 2 silently did nothing for a level-1 character (verified on IWD:EE). Clones copied them without routing the preset to the clone, they used a placeholder icon, and their names were the only strings BuffBot wrote into the game's TLK. To buff without the panel, right-click the actionbar gear and choose a preset.
  - Saves from earlier versions still carry the abilities. About two seconds after loading, BuffBot removes them from every party member, once per member and game, applying one opcode 172 effect per copy directly instead of queueing an action, so the removal also works while paused and during a run. A companion who joins later is handled the same way, and a member who leaves and rejoins is checked again. Until then, clicking a leftover ability does nothing. Failures are written to the log. The game's own record statistics can still name an old F12 ability among a character's favourite spells; BuffBot leaves them alone.
  - The installer no longer appends the eight innate names to the TLK and no longer copies `BFBOTIB.BAM` or `bfbot_strrefs.txt`. Strings an earlier version appended stay in the TLK, unused, because WeiDU does not remove appended strings on uninstall. `BFBT{slot}{preset}.SPL` and `BFBTRM.SPL` files an earlier version wrote into `override` are left in place and never cast.
  - `tools/patch_tlk.py` is gone: the development deploy needs no Python and never touches a TLK.
  - Catalog entries `@200`–`@207` (the innate names) and `@503`–`@506` (F12 feedback) are removed in all nine languages, and the LuaJIT warning `@500` no longer mentions F12.

### Fixed
- **Panel buttons on IWD:EE.** IWD:EE ships a `GUIOSTUL.BAM`, but its frames are unrelated texture fragments, so every plain panel button drew one. Where the panel falls back to the game's own buttons because the chrome art is missing, it now uses the running game's button BAM (`GUIBUTMT` on IWD:EE, unchanged `GUIOSTUL` elsewhere), chosen at runtime by `BfBot.Theme.ButtonBam()`. With the art, every game draws Pecca's plates.
- **Text size on IWD:EE.** Live rescaling mapped fixed BG2:EE font names to base sizes, so IWD:EE's `POSTANTI` and `SHERWOOD` text never rescaled. The map is now derived from the fonts the running game's styles actually use. A font that two BuffBot styles share at different sizes stays at its load-time size, with a warning in the log.
- **In-game test suite on IWD:EE.** `RefreshThreshold` probed with portrait-icon effects on the party leader, which fails on a leader whose own effects prevent that icon (IWD:EE's Enrage does); it now uses the first party member that can hold the probe and warns if none can. Prayer is found by its `SPELL.IDS` symbol (IWD:EE: `SPPR316`, where `SPPR327` is Storm Shell), the variant-spell check falls back to Spell Immunity when `SPWI422` has no variant table, and the item-ability check also accepts IWD:EE's Staff of the Hanged Man. On BG2:EE the tests resolve to the same spells as before, except that a clean install now runs the variant check on Spell Immunity instead of skipping it.
- **The panel's border was see-through along every edge.** The frame rect was inflated 14 pixels past the parchment on all four sides, a leftover from the generated leather border, which filled its rect opaquely and drew behind. Pecca's frame is the opposite: a thin rail lying flush with the atlas edge over a transparent middle. Inflated, the rail left the panel and what showed in the fifteen pixels between the parchment edge and the rail was whatever stood behind the panel — the action bar, the sidebar, the floor. The frame now draws on the panel's own rect, so the rail sits on the panel edge and the corner bosses on its corners, which is what the 9-slice is built for. All eight panels, the quick-preset menu included; a test pins each frame to its background.
- The resize hint no longer draws under the corner boss. `///` marked the bottom-right corner back when that corner was bare parchment; with the frame on its own rect the boss lands on exactly that 20×20 spot, and the two drew over each other. The hint is kept for an install without the frame art. The drag target is its own 80×48 handle and is unchanged either way.
- **The panel's bottom corners faced the wrong way, and two themes wore the wrong frame.** `BFBCORN` holds the two *diagonal* corners — frame 0 the top-left, frame 1 the bottom-right — not a corner and a state. Building the bottom pair from frame 1 unmirrored put the bottom-right ornament at the bottom-left and the other way round, so both swept outward instead of running along the rail. The accent-to-skin mapping was swapped the same way the control art's was, which put BG:EE's wine-red wedge on SoD's slate panel and SoD's gold triangle on BG:EE's red one. Three pure-yellow pixels in the middle of the BG2 bottom boss — a marker left in the source art, present in none of the other seven corner frames — are painted out of the atlas; the BAM itself is untouched.
- `tools/build_frame_atlas.py` builds the three frame atlases from the rail and corner BAMs. They were assembled by hand before, which is how the mapping above could be wrong with nothing to check it against; the builder documents what it reads off the art, and a test rebuilds the atlases and compares each shipped corner against all four candidates.
- **SoD and BG:EE wore each other's chrome.** The skin index into the control art was assumed, not read: skin 0 is BG:EE's red marble with gold filigree and a round socket, 1 is IWD's plain wood, 2 is SoD's cold steel with a square socket, 3 is BG2's dark stone. BuffBot mapped SoD to 0 and BG:EE to 2, so the SoD theme drew red marble buttons on slate and the BG:EE theme drew steel on red. The plate cycles and the `BFBCHK<skin>` files share that order, so the checkboxes were swapped with them.
- **Three list columns were unreadable on every dark panel.** Duration, Uses and Target carried no color of their own, so they fell back to the `normal_parchment` style's dark ink — which is right on BG2's parchment and invisible on the stone backgrounds the other four themes use. They and eight other labels now take the active theme's text color. The item tint on the two stone *light* themes was mixed for parchment as well, and printed rust on rust.
- **The lock glyph was all but invisible.** `BFBGLYPH` is light line art meant for the dark plates; on parchment it was a cream outline on cream. A locked row now draws it inside the checkbox column's own empty socket, which is the right size and the same visual language.
- The spell list is a whole number of rows at every panel height. It took whatever height was left over, and drew the last row clipped — a spell name sliced by the parchment edge. The leftover pixels go above the footer, where they are air.
- Theme colors never reached the screen. `text color lua` hands the engine one packed number, which it unpacks as alpha<<24 | blue<<16 | green<<8 | red — blue and red the other way round from the usual 0xAARRGGBB, as EEex's own `EEex_Options_Private_UnpackColor` shows. BuffBot returned the palette's `"{R, G, B}"` string instead, at 35 places in the menu and through every Lua color callback, so each label fell back to its style's default and all six palettes rendered the same near-black text — unreadable on the two light themes whose background is dark. `BfBot.UI._T` now returns the packed number and caches it per shade; `BfBot.UI._TRaw` still gives the authored string for callers that want the components.
- Dark mode darkens again. The eight veils drew with `rectangle 5`, and `rectangle N` picks a style rather than a color: style 5 tints warm, so switching to dark laid a warm film over the parchment and swallowed its texture instead of dimming it. They now use style 1, the same one the full-screen click-to-close dimmer has always used. The two light themes that carry a 60 veil of their own are dimmed neutrally by the same change.
- Variant spells (opcode 214 "spell menu" spells such as Protection from Elemental Energy) no longer refuse every target but Self. Their targeting was read from the selection wrapper the engine casts on the caster, while BuffBot actually casts the chosen variant directly — so the target picker locked the row to "(Self-only)" even when the variant targets a single creature. The picker, and the AoE decision during execution, now follow the selected variant. (#82)
- The Summons view can unlock targeting. A spell the classifier reports as self-only or party-wide disables every control in the target picker, and the Unlock button existed only in the party view, so such a row was a permanent dead end — which hit every variant spell. Summon spell entries now carry the same optional `tgtUnlock` field as party entries, and a clone seeded from its owner inherits the owner's unlock along with the copied targets.
- Closing the target picker with "Done" while the row is still locked no longer replaces the stored target with the classifier's default. Nothing in a locked picker can express a target, so there is no intent to save.
- **`BfBot.Test.RunAll()` no longer changes the player's own BuffBot setup.** The in-game suite drives the real persistence API on the loaded party, and a run that passed every phase replaced the leader's presets with defaults, imported a test export over the second party member, deleted the leader's own export in `override/bfbot_presets`, reset the saved panel position and size, dropped the font size to medium and left `BB_TestKey`, `MpControlMode` and `RefreshBelow` in `baldur.ini`. Every phase that writes player state now works on deep copies of each party member's config and item-swap journal and of the classifier overrides, and the player's own tables go back afterwards, also when a check fails or a phase raises. The `[BuffBot]` keys in `baldur.ini`, the font size and the panel geometry return to their exact earlier values, removing a key the player never had; the export test keeps the bytes of both files it writes and restores or removes them. The leftover F12 innate phase removes its own test grant from the leader also when one of its cases raises. A value that cannot be restored fails the run with a message naming it. The guard covers `RunAll()` as a whole and each writing phase when run on its own.

### Known limitations
- A genuine area buff cast by a summon covers whatever stands near the *summon*, not the party, because the engine centers it on the caster. The picker still labels that case "(Party-wide)". Unlock the row and pick party members individually when the summon is not standing with the party.
- The in-game suite's `baldur.ini` restore is exact only where the engine has `Infinity_GetINIString` and `Infinity_RemoveINIEntry`, as BG2:EE and IWD:EE 2.7.3.0 do (both probed in a lab). Without `Infinity_GetINIString` it can only compare the numbers it reads back: string preferences cannot be read there at all, and a key the player never had comes back holding its default. Without `Infinity_RemoveINIEntry` a key a test created stays, and the run reports it as a restore failure.
- When `override/bfbot_presets` did not exist before, the export test leaves the empty folder behind. BuffBot creates it on the first export anyway.
- **Under 1 hour is a wide net, not a small top-up.** Durations are the ones the panel's Dur column shows, so a vanilla Stoneskin at 1h is already below that threshold the moment it is cast, and every run will cast it again. The option description and the README say so.
- The threshold is a *time* threshold. Stoneskin's real resource is its skins (opcode 218), so "timer still running, no skins left" is not covered; a charge-aware check needs its own work.
- A buff whose remaining lifetime cannot be read — a permanent effect, or one still inside its delay — keeps the old behaviour and is skipped. Only Force All reaches it; no threshold value can.
- `config.opts.skip` in the save schema is still unused. This release carries the threshold in `baldur.ini` instead of reviving that field; removing it needs a migration decision and is tracked in #84.

### Testing
- **The in-game suite is green on `main` with everything merged**: 28 phases, 0 failures, through `tools/lab_ingame_tests.py` (quiet lab `BuffBot-Dev`, BG2:EE 2.7.3.0 with EEex v1.3.1, guards clean). Its first run on the merged tree was not — see the plan-model note below — which is what the gate is for.
- The Plan Model phase asked for a full house. It builds one request per buff group from a source that exists and has a use left, then required all of them to be allocated. On a real party they are not all servable: the pools are finite and shared, and a self-only source cannot stand in for another caster's, so a group whose first source is spent by an earlier request finds no substitute. On the dev lab's party that is Spell Immunity, 16 of 17. The phase now checks what is actually invariant — every request gets a decision, and every refusal names a reason from `BfBot.Plan.REASON`, which is where step 3's catalog keys come from — instead of a count the allocator never promised.
- **IWD:EE support and the F12 removal:** the full automated suite passes **1224 tests**. New here: installing both components on IWD:EE, the LuaJIT helper on IWD:EE's EEex layout, rejecting a game outside the supported set, the engine button BAM per `engine_mode` and the menu's lack of a hardcoded `GUIOSTUL` (since the merge below: neither the menu nor the chrome helpers name an engine button BAM), font maps derived from BG2:EE and IWD:EE styles (including shared and differently cased fonts), the in-game refresh probe moving off a party leader who blocks it, and the removal of leftover F12 innates (one permanent opcode 172 per copy, once per member and game, again after leaving and rejoining, recorded before a failed removal, one warning when the innates cannot be read or a copy stays, no LuaJIT I/O needed, the click stub). The installer tests now assert that BuffBot changes no TLK on install, upgrade, language switch or uninstall. Gone with the feature: the F12 routes of the quick-access matrix, the innate grant and recharge tests, and the TLK patcher's deploy checks.
- **Lab check, IWD:EE 2.7.3.0 with EEex v1.3.1** and Bubb's Spell Menu Extended v5.2, two quiet labs, run before the F12 innates were removed. Lab A: BuffBot's helper activated LuaJIT. Lab B: EEex's own LuaJIT component did, and the helper detected it and changed nothing. Both: `RunAll` passed all 27 phases. Lab A: panel with IWD button art, a run skipped an already active Armor, configuration restored by a main-menu load and by an in-game reload over a changed in-memory state, and removing **In-Game Buff Automation** left LuaJIT in place. Lab B: Cast All clicked in the panel cast Bless, a stock save and in-game reload restored the saved configuration byte for byte over a changed one, and the refresh-threshold phase passed 34/34 with the leader blocking the probe icon.
- **Lab check, BG2:EE 2.7.3.0 with EEex v1.3.1** (clone of the dev lab, before the removal): the panel kept the stock `GUIOSTUL` buttons, the theming checks mapped `NORMAL`/`STONESML`/`REALMS` to 12/14/18 as before, and `RunAll` passed all 27 phases.
- **Lab check of the F12 removal, IWD:EE 2.7.3.0 with EEex v1.3.1** (Lab B). The previous build was upgraded the way a player does it: this branch's release archive extracted over it, then both components reinstalled through WeiDU. WeiDU succeeded, `BFBOTIB.BAM` and `bfbot_strrefs.txt` were gone, the new catalog was in place, and the English TLK stayed byte-identical, its eight old innate names included. The save that carried two innates per member: all six members lost them as the load finished, with one log line each, and neither the known nor the memorized list kept a copy. Saved and reloaded in game: nothing left and nothing removed again. The same old save loaded again in the same session, where the members keep their object ids: its innates were removed again, because the game-destroyed listener had cleared the record. `RunAll` passed all 27 phases (`LegacyInnateCleanup` 16/16), and preset 1, started through the functions behind the actionbar gear's preset menu, ran to *Done*. That save's record statistics still name two old innates as favourite spells.
- **Lab check of the F12 removal, BG2:EE 2.7.3.0 with EEex v1.3.1** (Lab C, raw deploy). A save written by the previous build with two innates per member (twelve entries in the known and memorized lists) lost all of them right after loading with this build, and the game saved afterwards holds no `BFBT` reference at all. `RunAll` passed all 27 phases (`LegacyInnateCleanup` 13/13), and preset 1, started the same way, had both casters cast Armor and Shield. The second caster cast only because the `RunAll()` run just before had imported a test export over that member's config, which #95 fixed; in the save itself only the leader's preset holds those spells, and after the merge below only the leader casts them. The TLKs stayed unchanged.
- **After merging `main` into the IWD:EE branch** (the chrome art, the cast-order toggle, the `RunAll()` restore and the plan model) the full automated suite passes **1463 tests**. New or adapted with the merge: each chrome helper falls back to the running game's own button per `engine_mode` (`GUIBUTMT` on IWD:EE, `GUIOSTUL` elsewhere) and none names an engine BAM itself; the leftover F12 innate phase leaves the player's state as it was, removes its own test grant from the leader also when one of its cases raises, removes only leftovers the safety tick has not reached yet, and leaves a leftover it cannot probe with untouched; and the IWD:EE refresh-probe tests run against a stub that now has what the restore needs.
- **Lab check after the merge, IWD:EE 2.7.3.0 with EEex v1.3.1** (Lab B). The merged build's release archive was extracted over the previous one and both components reinstalled through WeiDU: the English TLK stayed byte-identical, and all 213 mod files in `override` match the build. The panel draws Pecca's plates and tabs; with the chrome art switched off it draws IWD:EE's own `GUIBUTMT` and marks the open tabs with its pressed frame, with no texture fragments. `RunAll()` passed all 28 phases (Plan Model 14/14, `LegacyInnateCleanup` 16/16, `RefreshThreshold` 34/34). With the lab fixture of `tools/lab/lab_state.lua` applied (extra presets, locks, repeats, an export), all 64 compared fields of player state were identical before and 20 seconds after `RunAll()`; IWD:EE's `baldur.ini` calls behave as BG2:EE's. After an in-game reload, preset 1 from the actionbar gear's menu functions ran exactly as before the merge: Protection From Evil cast, the second attempt skipped for want of a slot, *Done*.
- **Lab check after the merge, BG2:EE 2.7.3.0 with EEex v1.3.1** (Lab C, raw deploy). The save carrying two leftover F12 innates per member lost all of them on load, one log line per member. The panel draws Pecca's plates, and the stone `GUIOSTUL` with the art switched off. Preset 1 cast Armor and Shield and skipped Spell Immunity, which has no variant configured. With the fixture applied, all 46 compared fields were identical before and 20 seconds after `RunAll()`. 27 of 28 phases passed; Plan Model failed one check (#98, under Known limitations). Both labs ran through the quiet runner: guards clean, no audio, slot released.
- Not checked in game: BG:EE, EET, a BG new game, a BG companion joining from dialogue, IWD:EE UI mods (LeUI-IWDEE, Infinity UI++), SCS for IWD:EE, IWD NPC mods, Heart of Winter and Trials of the Luremaster areas, multiplayer, and removing **EEex LuaJIT Support** on IWD:EE.
- **The in-game suite now runs headless**, through `tools/lab_ingame_tests.py`: it takes a lab slot, starts the game hidden and muted, loads a save, sends `BfBot.Test.RunAll()` and copies `buffbot_test.log` out. It was the one gate that had to be typed into the console by hand, which is why it was the one that got skipped — and it had gone red without anyone noticing. **All 27 phases pass on `main`** (149 checks in Theming alone, 0 fail; the 9 warnings are all resources this clean install does not carry, such as Contingency and Prayer).
- The Theming phase was asserting against whichever palette happened to be active, with `bg2_light`'s own title colour hard-coded, so it failed on any other theme. It now sets the palette it is asserting about and puts the player's back. Its required-key list was hand-kept and had gone stale in both directions — still demanding `reset` long after that key was dropped, and never learning the ones the chrome work added. The key set is read off the default palette instead, and each palette is also checked for keys the default lacks.
- The full automated suite passes **1389 tests**. New since the chrome landed: that each footer button carries its state gate as `clickable` and not as `enabled`, and that its caption greys with it; that no footer row overlaps or leaves the panel at five panel widths from the 550px minimum to 1600; that the list is a whole number of rows at five panel heights; that the skin index matches the art's own order and every mapped skin ships its checkbox file; and that the target picker hides nothing for being locked while all four of its entry points and its row color refuse to act while it is. For the frame: each shipped corner is matched against all four candidates — the two source frames and their mirrors — and has to be the right one by a wide margin, because DXT5 costs up to 50 on a single pixel where gold meets slate inside one block.
- **Seen in a running game** (quiet lab `BuffBot-Dev`, BG2:EE 2.7.3.0 with EEex v1.3.1, 1920x1080): the panel was captured at 550x350, 560x380, 860x600, 900x620, 1090x730 and 1340x750, in all six themes, and with the target picker and the spell picker open. Captions fit their plates from 860 up and crowd without overlapping at the minimum; the footer holds together at every width; the search field, the lock glyph and the greyed controls read in all six themes. Lab guards clean, no audio, nothing left in the job.
- The chrome's own 19 tests: that no button names the engine art directly, that every one picks its plate through a helper and selects the skin's cycle, that the tabs use the tab plate and mark the open one through the frame helper, that no other button forces a frame, that all four lists scroll with the themed bar and that the installer and release builder both require it, plus each helper's fallback, the cached presence check, a partial install, an engine without a resource lookup, and a throwing lookup that must not cache an answer.
- The full automated suite passes **1381 tests**, 66 of them new for the plan model: the allocator's augmenting path, every rejection cause, pool keys for prepared, spontaneous, item and summon casters, repeat expansion and its ceiling, the catalog policy, radial detection and its caching and fail-closed path, the queue shape the executor already accepts, a refused partial plan, and migration of per-character presets including priority order, named targets, area and radial targets, and the two refusal cases.
- `BfBot.Test.PlanModel()` is a new in-game phase inside `BfBot.Test.RunAll()`. It plans the real party read-only and checks what no offline test can: that the snapshot sees the live party, that no pool claims more uses than the scan reports, that every allocated request is servable and no pool is overspent, and that the live preset migrates without losing an entry. It first ran in game with the IWD:EE merge below: 14/14 on IWD:EE, and one failed check on BG2:EE for a party with Spell Immunity memorized, a bug in the phase's own requests (#98).
- The full automated suite also passed **1315 tests** after merging v1.12.0, 15 of them new for #82, including the variant target shape read from the sub-spell, the parent verdict kept when a variant SPL cannot be read, the Summons-view unlock-and-save path, the locked-Done no-write guard, summon-schema validation of `tgtUnlock`, clone seeding, and `all` expansion for a party-wide variant.
- Offline evidence from the reference install: 247 of its 249 opcode-214 abilities have ability target type 5 or 7 (caster), while the variants they select are single-creature or party-wide spells. `SPWI422` → `DVWI426` → `SPWI319`/`SPWI320`/`SPWI512`/`SPWI517`, all single-creature.
- **Lab check, BG2:EE 2.7.3.0 with EEex v1.3.1** (quiet lab `BuffBot-Summons`, guards clean, 335 s run, on v1.10.1 plus this branch — before the v1.12.0 merge below): a real allied Djinni summoned in game offered exactly one buff row, Ghost Armor, which the classifier reports as self-only — the dead end as reported. The picker opened locked "(Self-only)", Unlock then cleared the lock and wrote `tgtUnlock = 1` into the **summon** preset, the chosen party member was stored as `{Zorl}` and survived a view refresh, and the resulting queue read `Ghost Armor -> Player3 (Zorl)` from caster ref `summon/139462735`. For the variant half, read from real resources through the mod's own code: a real opcode-214 parent (`SPWI510` Spell Immunity, ability target type 7) reports self-only and stays locked, all eight of its variants are genuinely self-only and stay locked, while the real variant sub-spells of the reported spell (`SPWI319`/`SPWI320`/`SPWI512`/`SPWI517`) report target type 1 and unlock the row, after which confirming the picker stored the picked party members and resolved them into per-member queue entries.
- Not verified in game: the reported spell's own menu form (`SPWI422` as an opcode-214 parent does not exist in a clean install — only in a modded one), and an actual cast landing on the target. **The merged state has not been checked in game**: the lab run predates the v1.12.0 merge, the lab still holds the pre-merge build, and it was deliberately not re-run — the behaviour under test is covered by the automated suite, and the reported spell's menu form does not exist in a clean lab, so a repeat run could not have shown anything new.
- With the `RunAll()` fix the full automated suite passes **1394 tests**. The 79 new ones in `tests/test_runall_restores_player_state.py` run the real phases under LuaJIT against a party with two configured members, one of them in the middle of an item swap, a member without a config, classifier overrides, its own `baldur.ini` values and two export files, and compare all of it before and after: the same tables, the same content, the same bytes, and nothing queued on a sprite except the Quick Cast remover. They cover every phase that writes player state, with variants for a preference or an export the player never had and for a raise injected after the first write, the whole `RunAll()` over the shipped phases, and the guard's own failure paths. With `main`'s `BfBotTst.lua` at least one of them fails for each of these phases. Structural checks pin that each writing phase runs guarded, that the phases left unguarded reach no writer, and that every `[BuffBot]` key BuffBot writes is one the guard keeps.
- **Lab check of the `RunAll()` fix, BG2:EE 2.7.3.0 with EEex v1.3.1** (disposable clone `BuffBot-RunAllRestore-20261026` with its own profile; quiet runner, guards clean, no audio): a save with three configured party members — renamed and added presets, Quick Cast, an active preset, locks, repeats, a target table with unlock, an include override, a moved and resized panel, font size 3 and the leader's own export. On `main`, a `RunAll()` that passed all 27 phases replaced the leader's and the second member's configs, deleted the leader's `Zyntris.lua`, set `PanelX`–`PanelH` to -1, created `BB_TestKey`, `MpControlMode` and `RefreshBelow`, and dropped the font size to 2. With the fix all 27 phases pass and all 47 compared fields — each member's serialized config and its table identity, item-swap journal and BuffBot innates, every `[BuffBot]` key including the absent ones, the export's bytes, the overrides and their table, font size, palette and panel geometry — are identical before and 20 seconds after `RunAll()`. After saving and reloading, the 43 fields that outlive a reload are identical again, and so are the export file and the `[BuffBot]` keys the engine wrote back to `Baldur.lua`. Run twice, the second time through the new `tools/lab_runall_check.py`.
- Not checked in game for the `RunAll()` fix: BG:EE and EET, a save with an unfinished item swap (offline only), and the `baldur.ini` fallback for an engine without `Infinity_GetINIString`.
- The failed-UDAux-read contract (#42): a read that raises hands back nothing, creates no defaults and warns once with the character's name; a character with no config yet still gets defaults, silently. Three checks beside the marshal-scrub coverage that closed #59.
- The threshold work brought the suite to **1300 tests** at the time, with 116 new checks covering the per-timing-mode duration reader, the longest-readable-deadline fold, threshold resolution and validation, Force All as a flag that outranks every threshold and reaches permanent effects, the preconditions Force must *not* weaken, `_CheckEntry` for spells, state markers and multi-ability items, the plumbing through both the normal and the accelerated start path, and the panel toggle.
- A new in-game phase `BfBot.Test.RefreshThreshold()` applies one tagged effect per timing mode to the party leader, reads each one back, exercises the threshold, the force flag and the skip decision, and removes the probes again. It runs inside `BfBot.Test.RunAll()` and passes 34/34.
- **Lab check, BG2:EE 2.7.3.0 with EEex v1.3.1** (disposable clone, own save profile): the in-game phase passed 28/28. End to end on Protection From Normal Weapons, with 1m 42s left: with the option off the log read `SKIP ... (already active: SPWI511, 1m 42s left)`, and with the threshold at one hour `INFO ... (refreshing: SPWI511, 1m 36s left, threshold 1h)` followed by the cast. Force All cast a fully active Shield again. Live vanilla Armor was measured too, and it is why the fold prefers readable deadlines: its `op174` sits in timing mode 7 forever beside three mode-4096 effects with the real 45-minute deadline.
- **Engine measurements** behind the reader, recorded in the knowledge base: on an applied effect, encoded timing modes 0, 10 and 4096 all become mode 4096 with an absolute deadline in game ticks; 1 and 9 stay permanent; 3 becomes 6 and 4 becomes 7 while the delay runs, where the stored value is the end of the *delay*, not of the buff. A live `m_durationType` must not be masked with `0xFF` — that would turn 4096 into 0.
- **Re-checked after merging v1.11.0**, same lab: the full `BfBot.Test.RunAll()` passes all 27 phases, the refresh phase 34/34. Force All was confirmed to survive the accelerated start path live — with the rate at 2x, `Exec.Start` received force mode 2 — so simulation speed does not change what a run skips.
- **Force All verified live as an override, with the option off** (`RefreshBelow=0`) on a permanent effect, the case no threshold can reach:

  ```
  # Active: Skip          SKIP: Zyntris -> Summon Djinni (already active: SPWI718, permanent)
  # Active: Refresh Low   SKIP: Zyntris -> Summon Djinni (already active: SPWI718, permanent)
  # Active: Force All     INFO: Zyntris -> Summon Djinni (refreshing: SPWI718, permanent, force all)
  ```

  The lab's `[BuffBot]` settings and the force selection were restored afterwards.
- The in-game phase now wraps everything that writes `baldur.ini` or applies a live effect in a `pcall`, and removes the probe effects and restores `RefreshBelow` unconditionally. Verified in the lab by injecting a failure mid-phase: `RefreshBelow` came back as the player's own 45, no probe effect was left on the protagonist, and the phase reported a failure instead of a pass. F12 was driven through its real opcode-402 handler with the selection at 0, 1 and 2 and carried each one into `Exec.Start`, and into `Fast.Start` at 2x. It runs inside `RunAll()`, so an error in the middle could previously have left a permanent portrait-icon effect on the protagonist and `RefreshBelow` at a clamped maximum — "re-cast everything, always" with no visible cause. A failure inside the guarded part now fails the phase instead of being counted as a pass.
- Also fixed while here: the Target Picker phase required a second party member to exist but not to have a *different* display name. On a save with two members called the same thing, a name-based target legitimately resolves both to the first slot, and the phase failed on correct behaviour. It now picks a member with a distinct name and warns when there is none. Unrelated to this feature; the underlying ambiguity — two party members sharing a display name cannot both be targeted by name — is filed as #87.
- Not checked in game: the EEex options entry and the panel toggle clicked by hand, BG:EE, EET, the Force All interaction with Quick Cast, summon casters, and item powers with a measured remaining duration. Two log-only corrections — the threshold's wording and suppressing the SPLSTATE false-positive notice on a refresh — have automated coverage but were not re-run in the lab.

## v1.11.0 (2026-10-24) — selective BuffBot Redux improvements

Adapted from [Zach Hopkins' BuffBot Redux](https://github.com/zach-hopkins/bg-eeex-buffbot), with thanks and credit. Character-based presets, manual cast priorities and the classic BG presentation remain the primary workflow.

- Match active-effect resource names without case sensitivity, preserving the source/opcode/state checks that distinguish shared SPLSTATE markers.
- Add a named preset picker on right-clicking the HUD gear and keep its position within the screen. Existing F12 abilities remain available.
- Add buff-name search without changing stored priorities or which enabled buffs a preset casts.
- Discover item buff powers delivered through bounded immediate child spells and retain supported classifier misses for manual Add. Powers requiring an interactive spell picker remain manual-only; scrolls and wands remain outside discovery.
- Use the applicable caster level when estimating child-spell durations, including fixed levels supplied by opcode 146.
- Add optional 2x/4x temporary simulation speed. Normal remains the default. Accelerated runs retain the existing spell/item execution paths and suspend Quick Cast for that run, including late-joining summons. Saved Quick Cast settings and rendering/FPS preferences are preserved.
- Restore temporary speed on completion, stop, combat, unsafe UI state, load/exit and timeout. Multiplayer acceleration is unavailable.
- Ignore delayed or duplicate execution callbacks from an earlier run after Stop/restart, including across module reloads.
- Preserve healthy long and paused runs; stalled execution uses the existing game-time progress watchdog.
- Refuse accelerated F12 starts if the speed module is unavailable, and roll back partial speed writes when startup fails.

- Fix configured spell variants bypassing casting time and aura: use the normal no-decrement cast action and consume only the parent's availability bit, preserving other memorization flags.
- Fix wearable items being rejected for characters without a kit. Explicit no-kit restrictions and other eligibility checks remain enforced.
- Restore temporarily equipped items through the inverse exchange, avoiding a native BG2:EE 2.7.3.0 first-backpack-slot overwrite that could corrupt the character name and crash the game. Empty equipment slots and interrupted restores are covered.
- Keep detected stances excluded from automatic buffs even when they expose a variant picker, and refresh the panel's completion status while it remains open.

- Draw the enable and lock cells with real artwork instead of `[X]` and `[L]`, in the style of the active theme (BG2, SoD or BG1). The artwork comes from Zach Hopkins' BuffBot Redux and derives from Pecca's Infinity UI++, used with permission — see [ATTRIBUTION](ATTRIBUTION.md), whose terms it keeps. Infinity UI++ is not required and none of its files are touched. An install without `buffbot/visual` still shows the text markers.
- Label the spell list's columns. The headers are captions only: the row order is the cast order, so sorting stays the explicit Sort button and stored priorities are never rewritten behind your back. Translated in all nine catalogs.

Tooling: the EEex globals scanner now collects only name-shaped string constants, so a byte-range Lua pattern such as the search field's `[\194-\223][\128-\191]` no longer breaks the scan. `EEex_CChitin` is recorded as an EEex.dll binding type that the generator cannot list; EEex v1.3.1 writes `EEex_CChitin.TIMER_UPDATES_PER_SECOND` itself in `EEex_UncapFPS.lua`, and BuffBot's access is guarded and fails closed.

Validation: **1166 automated tests pass**, including installer/release checks. Hidden native BG2:EE 2.7.3.0 / EEex 1.3.1 labs verified Normal/2x/4x with two simultaneous casters, spell/item consumption, buff expiry, variants, temporary equipment swaps, interruptions, late-joining allies and rate restoration. The subsequent EET/SR/SCS/modpack matrix also passed with experimental Scroll component 430 uninstalled and the published alpha.13 banking fix installed; Normal/2x/4x took 20.866/10.429/5.279 s with the same resource consumption. Nine fresh full-stack screenshots cover search, status, speed and HUD presets at 1024×768 and 1920×1080. The 430-inclusive configuration remains unaccepted; BG:EE and 5E are outside this task's scope. Not checked in game: the column headers and the control artwork, both added after those labs. The artwork is drawn only when all five control BAMs resolve and the text markers return otherwise, and the checkbox frames were re-authored at the list's 36-pixel row scale, which only a running game confirms. See [the validation record](docs/validation-fork-qol.md) for measurements and limits.

## v1.10.1 (2026-10-20)

### Fixed
- The party leader now shows the "Combat detected - casting stopped" and "casting timed out" notices over their head. BuffBot called `EEex_Sprite_DisplayStringHead`, which no EEex release defines, and a `pcall` hid the error, so both notices were always lost; stopping itself worked. The notices now use the engine's overhead text message with the translated text. If that message cannot be queued, the notice goes to the message log and a one-time error names the cause. (#76)
- The `BfBot.Probe` area probe tries `EEex_Area_GetVisible` and `EngineGlobals.g_pBaldurChitin` instead of three globals that never existed.

### Testing
- A new check fails when BuffBot's Lua or menu code uses an `EEex_*` global that EEex v1.3.1 does not define. `tools/eeex_globals.py` generates the list of defined names from the EEex v1.3.1 source. Every EEex global BuffBot now uses also exists in EEex v1.2.0 and v0.11.0-alpha.
- The full automated suite passes **673 tests**.
- **Lab check, EET 2.7.3.0 with EEex v1.3.1:** with the fixed core loaded at runtime, `BfBot._DisplayOverhead` made the engine attach a floating text object over the party leader with the exact combat-stop notice, in English and in German with UTF-8 characters. `EEex_Sprite_DisplayStringHead` is nil there. Not checked in game: a real combat stop during a buff run, the drawn text on screen, EEex v1.2.0, BG:EE and BG2:EE outside EET, and the in-game `BfBot.Test` suite.

## v1.10.0 (2026-10-06)

### Added
- Discover each F8 Use Item buff power on identified carried items, including secondary weapon abilities and backpack equipment. Each power has its own configuration and available-use count; existing spell and item presets remain supported.
- **Inventory item use** in EEex options: use powers from inventory by default, or equip, use, and restore wearable gear. Potions are consumed directly in either mode, with normal engine charge and consumption rules.
- Save unfinished equipment swaps for recovery after interruption or loading. Recovery checks the expected equipment before restoring it, preserving intervening manual changes.

### Limitations
- Automatic swaps exclude chest armor, unusable or conditionally usable gear, and ambiguous copies sharing an item resource. Equip the desired item manually in these cases. Scrolls, wands, and container contents remain deferred.

### Testing
- The full automated suite passes **652 tests**, including per-ability scanning, charge selection, the EEex setting, equipment eligibility, interrupted exchanges, save/load recovery, and existing installer/release-package checks. Built-in item tests now check all ability indices, carried sources, and precise queue identities.
- Offline inspection of BG2:EE 2.6.6.0 confirmed the native equipment-swap behavior and ability charge-counter selection.
- No deployment or live-game validation has been performed for this change. BG:EE/BG2:EE acceptance, including interrupted swaps and save/load recovery, remains pending; the maintainer explicitly deferred playtesting until after release.

## v1.9.0 (2026-09-27)

### Stable release
- BuffBot graduates from alpha with the existing v1.9.0-alpha functionality. This release updates version numbers and documentation; it makes no gameplay or save-format changes.
- Existing presets remain compatible. Install the update through WeiDU using the normal two-component update procedure in the README.
- 5E Spellcasting compatibility remains explicitly experimental, with the same documented limitations and playtest coverage.

### Testing
- The full automated suite passes **535 tests**, including installer and release-package checks.
- No new in-game testing was performed for this version-and-documentation release. Existing playtest evidence and compatibility limits are unchanged.

## v1.9.0-alpha (2026-09-21)

### Added
- **Experimental 5E Spellcasting compatibility.** With subtledoctor's [5E Spellcasting](https://github.com/UnearthedArcana/5E_spellcasting) installed, converted casters use normal spell names and presets while 5E handles preparation and shared spell slots. BuffBot casts through 5E's own abilities, hides their duplicate internal entries, and waits for the spell-list refresh between casts. Basic BG2:EE casting has been user-tested; wider compatibility remains experimental. (#27)
- **`BfBot.FiveE.Diagnose()`** — console command that writes a 5E report (mapping table, per-character states, wrappers, and row availability) to `buffbot_5e.log` for bug reports.
- **5E documentation and tester guide** — the README describes the current state, expected delay, and limitations; the release archive includes [a short playtest checklist](docs/5e-spellcasting.md).

### Compatibility
- Converted casters skip spells that open a variant selection popup (for example Protection from Elemental Energy); cast those manually. Unavailable spells are left out when building a preset's cast list. If a queued spell becomes unavailable, its skip message explains whether it is unprepared or has no casts left at its level.
- When the prepared spell and the spell actually cast differ, BuffBot uses the delivered spell's targeting and classification while preserving the visible spell's name and manual include/exclude choice. Delayed 5E refresh callbacks from a stopped run cannot resume a later run.
- A preset entry that pointed at a `d5z<N>i` wrapper innate (only reachable through the Add picker's non-buff section before this change) stops casting — enable the real spell instead.
- No save-schema change; all 5E data is derived at scan time.

### Fixed
- **Avoid repeated spell-list work during 5E casts.** Notifications from 5E removing and restoring casting abilities now schedule one panel refresh instead of rebuilding the open panel for every change. Generated 5E casting abilities also bypass normal buff analysis, which previously followed their large internal helper spells.

### Testing
- The full automated suite passes **535 tests**, including 46 new regressions covering the mapping table, wrapper validation, shared pools, unprepared and exhausted rows, the strip/regrant window, mixed-family indices, delivered-spell targeting and Project Image identity, manual overrides, stop/restart callbacks, the wrapper cast path, helper-scan avoidance, and batched panel refreshes.
- **User playtest:** BG2:EE 2.6.6 with EEex 1.2.0/LuaJIT and 5E Spellcasting 2.7.2. After the performance correction, the user reported that a short arcane buff preset with Quick Cast worked well, with a small pause between casts. Logs show completed runs and active-buff skips. 5E's scheduled one-second refresh still applies; BuffBot's readiness checks can add a little extra time.
- Exact shared-slot consumption/exhaustion, rest and preparation changes, divine and multiclass/dual-class casters, mod-added spells, clones, BG:EE, EET, and the in-game `BfBot.Test.RunAll()` suite were not fully playtested for this release. Automated coverage does not replace those checks.

## v1.8.4-alpha (2026-09-10)

### Fixed
- **Unidentified items stay hidden in BuffBot.** Inventory scans now check each item's identification flag before reading its name or abilities. Unidentified potions and equipment cannot appear in preset lists or the Add picker, including through saved settings or classification overrides. Mixed stacks count only identified copies; items become visible after identification and the next panel refresh.

### Testing
- The full automated suite passes **489 tests**, including 32 new regressions covering inventory regions, combined item flags, mixed stacks, unavailable identification flags, saved settings, and visibility after identification or replacement by unidentified copies.
- In-game validation is pending. BG1EE, BG2EE, and the in-game `BfBot.Test.RunAll()` suite were not run for this fix.

## v1.8.3-alpha (2026-08-31)

### Fixed
- **Unavailable or exhausted spells in preset lists remain configurable.** Rows with no current cast availability stay greyed out, but their checkboxes can now be enabled or disabled for a later rest or any other availability change. Casting still requires live availability; this changes preset editing only.

### Testing
- The full automated suite passes **457 tests**, including a regression that toggles a count-zero spell both on and off while preserving its muted presentation and unavailable state.
- **Live BG2:EE validation:** the deployed fix kept an unavailable spell greyed out while allowing both enable and disable actions; the user confirmed the behavior works.
- BG1EE, the broader compatibility matrix, and the in-game `BfBot.Test.RunAll()` suite were not rerun for this release.

## v1.8.2-alpha (2026-08-26)

### Fixed
- **Active-buff detection no longer confuses permanent administrative residue with a live spell on heavily modded installs.** For spells that declare opcode-282/328 state markers, BuffBot now confirms an active buff using the matching source resource, marker opcode, and state ID. This fixes later Free Action casts being skipped when Klatu component 2070 leaves a permanent `SPPR403` opcode-101 effect and SCS Detectable Spells shares state 67 with another protection. (#69)

### Compatibility
- The fix is resource-driven rather than specific to Free Action. Marker identity is tracked separately for wrapper parents, opcode-146 children, opcode-214 variants, and caster-level-specific abilities. Markerless spells retain the existing source-effect fallback, item behavior is unchanged, and the save schema is unchanged.

### Testing
- The full automated suite passes **456 tests**, including opcode-282/328 markers, same-source residue, shared states from other resources, wrapper and child spells, variants, caster-level-dependent abilities, markerless spells, items, and queue metadata propagation.
- **Live BG2:EE validation:** BuffBot cast Free Action normally and skipped it while its own marker remained active. After resting, Klatu's permanent opcode-101 residue remained while Free Action's marker expired. With Death Ward independently activating shared state 67, BuffBot correctly cast Free Action again (`Cast: 1 | Skipped: 0`).
- The reporter's complete BG:EE/GOG/EEex v1.0 mod stack, BG1EE, the broader compatibility matrix, a three-recipient queue, and the full in-game `BfBot.Test.RunAll()` suite were not rerun for this release.

## v1.8.1-alpha (2026-08-25)

### Added
- **BuffBot now ships nine complete language catalogs.** Italian, German, French, Spanish, Polish, Russian, and Brazilian Portuguese join English and Simplified Chinese. Italian was contributed and tested in game by Sauler89; the six other new catalogs began as AI-authored translations, with German reviewed by the German-speaking maintainer. Native-speaker corrections remain welcome. (#71, #72)
- **WeiDU and release packaging cover every shipped language.** All nine installer selections publish the matching UTF-8 runtime catalog while retaining TLK ownership only for the eight generated F12 innate names. The release archive includes every declared catalog and rejects missing, undeclared, or case-colliding language paths.

### Compatibility and scope
- This release adds catalogs, installer declarations, packaging coverage, and documentation only. It does not change runtime Lua, menu behavior, persistence, or the config schema.

### Testing
- The full automated suite passes **450 tests**. Coverage validates catalog parity, semantic keys and placeholders, all nine WeiDU language selections, same-process language switching, exact catalog/TLK ownership, and packaged-archive installs for every non-English language.
- The Italian contributor tested the translated UI and buff casting in game. The new German, French, Spanish, Polish, Russian, and Brazilian Portuguese catalogs have not been validated in game or at alternate resolutions/fonts. German received native-speaker review; the other five still await native-speaker review.

## v1.8.0-alpha (2026-08-22)

### Added
- **BuffBot is fully localizable and ships complete English and Simplified Chinese catalogs.** The selected language now covers the WeiDU installer, generated F12 innate names, every player-facing panel and runtime message, EEex Options, and default names for genuinely new presets. Existing saved, imported, inherited, and user-renamed preset names remain unchanged.
- **Runtime UI localization is file-backed.** WeiDU copies the selected UTF-8 catalog byte-for-byte to `override/bfbot_l10n.tra`; Lua reads UI, options, defaults, and player feedback directly from that file with per-key English fallback. Only the eight generated F12 SPL names remain TLK-backed through catalog entries `@200`–`@207` and `bfbot_strrefs.txt`.
- **Localization-aware release packaging and contribution guidance.** Release archives retain complete nested language catalogs, the reusable builder is covered by an extracted-archive Chinese install, and the README welcomes complete language PRs with exact ID/placeholder validation and translator credit. The Simplified Chinese catalog builds on [robovoid's PR #50](https://github.com/Chrizhermann/bg-eeex-buffbot/pull/50).

### Compatibility and safety
- **A native startup crash drove the file-backed correction.** The first BuffBot-owned UI `Infinity_FetchString` call crashed during `M_BfBot.lua` loading and again after deferral to the main-file-loaded listener; Lua `pcall` could not contain the engine access violation. Runtime localization no longer crosses that native boundary.
- **Project Image queue safety no longer depends on an English spell name or vanilla resref.** BuffBot identifies Project Image structurally from opcode 236 image type 2, including bounded opcode-146 child spells, while leaving Mislead and Simulacrum distinct.
- **Persistence/UI failure handling uses stable internal reason codes with localized display text.** Character names containing no ASCII filename characters now receive collision-safe `BuffBot-PlayerN.lua` export names instead of colliding as `Unknown.lua`.
- **Language switching preserves installer ownership and payload state.** Current helper-first installs switch the main component in one forced uninstall/install pass. Upgraded v1.7.0 main-first stacks safely switch by selecting both installed components together, as documented in the README.

### Testing
- The full automated suite passes **408 tests**. Coverage includes real WeiDU 249 English and Simplified Chinese synthetic installs across EEex v0.11 and v1, byte-exact selected catalogs, innate-only active-TLK changes, inactive/root TLK stability, current and released-v1.7 lifecycle switching, pre-existing catalog ownership restoration, the map-backed candidate migration, raw-deploy preservation, unsafe-path rejection, and installation from the packaged Chinese archive.
- **Live validation (2026-08-22):** On the Copy Copy BG2:EE + EEex installation, the corrected Simplified Chinese build loaded a game and opened BuffBot successfully. User screenshots confirmed readable CJK labels and acceptable panel layout at the tested resolution/font. Some captions appeared small: Text Size scales titles, lists, and clickable text, while classic stone-button captions remain at the engine's default size. Automated English startup and runtime restoration were also verified; there was no explicit English visual sign-off.
- Still pending: the full interaction/casting matrix, real Project Image behavior, non-ASCII import/export, save/reload and area-transition persistence, BG1EE, EET, alternate resolutions/fonts, the Project Infinity frontend, and WeiDU versions other than 249.

## v1.7.4-alpha (2026-08-21)

### Fixed
- New companions now inherit the protagonist's exact preset slots, names, and categories when BuffBot creates their first config. Their own discovered spells and items populate those presets disabled, Quick Cast starts off, sparse/deleted slots stay sparse, and returning companions with an existing personal config are never overwritten. (#41)

### Testing
- The full automated suite passes **297 tests**, including canonical protagonist selection, sparse preset indices, disabled recruit entries, empty scans, existing-config preservation, non-party exclusion, source isolation, and the loaded-listener path with EEex-style fresh sprite wrappers. Live BG2:EE + EEex acceptance in the Copy Copy installation confirmed normal dialogue recruitment, matching preset/F12 structure, disabled defaults, and save/reload stability.

## v1.7.3-alpha (2026-08-21)

### Fixed
- Portrait reordering no longer leaves stale slot-bound F12 preset innates. Reconciliation now purges old-slot entries and restores only the character's current-slot buttons; stale clicks are rejected and refreshed before they can run the preset for the old slot's new occupant. (#57)

### Testing
- The full automated suite passes **291 tests**, including stale-slot rejection, purge-before-regrant reconciliation, deferred refresh during active runs, retry after refresh failure, and unchanged matching-party/non-party paths.
- Manual BG2:EE + EEex acceptance in the Copy Copy game installation confirmed the portrait-reorder case is fixed.

## v1.7.2-alpha (2026-08-21)

### Fixed
- Active preset selections 6–8 now survive config validation and save import; invalid or missing selections reset safely to preset 1. (#52, #58)

### Installer
- **BuffBot's main component now fails before changing the TLK or override when the exact EEex LuaJIT loader state is not active.** The error directs normal and Project Infinity users to enable EEex LuaJIT or install BuffBot's helper first, preventing a successful-looking main-only install with an unusable loader state. (#36, #62)
- **The existing LuaJIT helper is declared before the main component while retaining its historical component ID 1 (main remains 0).** Selecting both in one WeiDU run activates or repairs LuaJIT before main validation; an exact runtime activated externally by EEex is accepted without a BuffBot component-ownership requirement.

### Testing
- The full automated suite passes **284 tests**, including synthetic EEex v0.11/v1 coverage for inactive main-only rollback, externally-owned active state, combined helper/main ordering, safe wrong-order recovery, the required two-component legacy update, recoverable main-only update rejection, legacy helper/main uninstall ownership, and active-preset validation/import.
- On a disposable fresh BG2:EE copy with EEex 1.2.0, released v1.6.1 main-only without LuaJIT reproduced the loader/game process exit. The current main-only install rejected the unsafe state without changing product files, helper-plus-main launched successfully, uninstall restored the loader and DLL state exactly, and the historical two-component upgrade succeeded. The reporter's complete megamod stack was not reproduced.

## v1.7.1-alpha (2026-08-20)

### Fixed
- **Preset targets now survive character display-name changes.** BuffBot still resolves exact current display names first, then falls back to the character's stable, case-insensitive death variable when the stored name is stale. This applies consistently to Cast Character, Cast All, and allied-summon queue construction. (#51)
- **An unresolved single-character target can no longer become a party-wide cast.** Stale or unknown single names now produce no queue entry, matching the existing safe behavior for unresolved names inside multi-target lists. Valid members of a partially stale target list remain in their original order.

### Diagnostics and compatibility
- When every configured target for an otherwise castable spell is unavailable, the queue builder now records a diagnostic naming the caster and spell. Existing presets and exports require no migration or schema change; protagonist targets continue to use their display name because CHARNAME normally has no usable death variable.

### Testing
- The automated suite passes **256 tests**, including exact-name precedence, case-insensitive death-variable fallback, empty and `None` handling, unknown single targets, partial multi-target lists, party and summon caster shapes, repeats, and build-skip plumbing across all three queue builders.
- Live BG2:EE 2.6.6.0 + EEex 1.2.0 validation passed on the disposable test install: Imoen was temporarily renamed to Mione while a preset retained `Imoen`; BuffBot resolved Player2, built one Armor attempt, and completed the real cast on Mione. An unknown stored target built zero attempts, and the temporary name/config changes were restored. BG1EE and the broader compatibility matrix were not re-exercised in this pass.

## v1.7.0-alpha (2026-08-20)

### Added
- **Activated equipped items and inventory potions can now be configured as buff sources alongside spells.** BuffBot scans equipped/body and weapon slots, the three curated quickitem/fill slots, and potions anywhere in the backpack. Item rows are keyed by ITM resref, tinted separately in the mixed list, and start disabled in every new preset. The engine resolves the current slot or stack at cast time through `UseItem`, so moving or stacking a configured item does not break the preset. (#21)
- **Item-aware execution and active-effect checks.** Item attempts bypass Quick Cast, independently recheck charges/stacks and active effects at R1–R5, and follow opcode-146 sub-spell references when a wrapper item applies its lasting effect through a child SPL. The same queue path is used by Cast Character, Cast All, and generated F12 preset innates.
- **Picker item section and theme support.** Removed item rows can be recovered under a separate Items subsection; item rows use the new `itemColor` key across all six themes and never show spell-variant controls.

### Persistence and compatibility
- **Config schema v10 adds `kind="spl"|"itm"` to party preset entries.** Schema-v9 saves migrate lazily by tagging missing party kinds as spells. The migration also preserves development saves written by the earlier item-v8 branch while retaining main's summon and repeat migrations. Summon presets remain kindless and spell-only.
- Imported item entries remain stored while the item is absent and reappear when reacquired; the UI hides the absent row without deleting its settings. Items remain party-only: summon discovery, clone seeding, and summon queue construction reject item rows.

### Safety and scope
- `UseItem` can select only ability 0, so BuffBot admits an item only when ability 0 itself is a classified buff with a supported target. Higher-index weapon buffs remain excluded and tracked in #53. SPL and ITM classifier caches are source-qualified so a same-resref spell can never admit an unsafe item ability.
- Scrolls, wands, container contents, and inventory search remain deferred. Scroll and wand categories are rejected even in quickitem slots; backpack non-potions are rejected even though the engine could use them by resref.

### Testing
- The automated suite passes **249 tests**, including both schema-v8 lineages, v9→v10 migration, summon/item isolation, same-resref cache collisions, item repeats, fresh-sprite execution, picker recovery, deferred categories, duplicate stacks, and absent-item persistence.
- Live BG2:EE 2.6.6.0 + EEex 1.2.0 validation passed on the disposable test install: integrated `BfBot.Test.RunAll()`, default-disabled rows, quickslot and backpack potion consumption, equipped-item charges, active-effect skipping, R2 rechecks, Quick Cast bypass, generated F12 execution, marshal/export/import round trips, party-only scanning, and combat interruption with an item still pending. BG1EE and the broader EEex compatibility matrix were not re-exercised in this pass.

## v1.6.4-alpha (2026-08-20)

### Fixed
- **Spell-row selection no longer disappears during event-driven spellbook refreshes.** BuffBot now tracks the selected spell by resource reference plus the exact caster, preset, and Party/Summons context, then restores its current row and variant state after count or list rebuilds. Selection clears safely when the spell disappears or the user changes context instead of transferring to whichever spell occupies the old numeric row. (#67)
- **Selection-dependent actions remain anchored to the intended spell across refreshes and reordering.** Target and variant dialogs retain the parent spell identity, Sort by Duration follows the selected spell, and repeat, lock, priority, target, variant, and remove actions cannot drift onto another row during a native list-widget update.

### Performance and compatibility
- **Quick-list events rebuild only the relevant visible caster while preserving per-sprite cache invalidation.** Internal `BFBT` events and unrelated sprites no longer cause unnecessary visible refreshes. Listener registration is idempotent across F5/menu reloads and dispatches through the current BuffBot namespace after a development hot reload.

### Testing
- Added an in-game `SelectionRefresh` phase and automated coverage for reordered rebuilds, disappearance and exact-caster replacement, Party/Summons context switches, target and variant anchors, duration sorting, one-frame widget clobbers, event filtering, and listener reloads. The full automated suite passes (232 tests). The #67 patch also passed the in-game suite and manual unpaused selection checks on BG2:EE 2.6.6.0 with EEex v1.2.0 before integration with the v1.6.3 changes.

## v1.6.3-alpha (2026-08-19)

### Added
- **Per-spell repeat counts from R1 through R5 are available for party and summon presets.** Click the repeat cell in a spell row to increase it, or use the selected row's **Repeat: N** button: left-click increases and right-click decreases, with wrap-around in both directions. Repeat settings remain editable while a spell has zero available uses.
- **Repeat execution is target-major and preserves spell priority.** At R2, targets A and B run as A, A, B, B. A party-wide AoE at R2 casts twice total rather than twice for every party member.

### Safety and compatibility
- **Every repeat is independently checked before casting.** BuffBot rechecks spell availability, target state, and active effects each time. An attempt that reaches the cast path consumes one available use and observes normal aura and casting time unless the preset's Quick Cast mode applies; attempts skipped for no remaining use, a dead caster or target, or an active buff consume nothing. Ordinary summoning spells can continue while uses remain, but repeats never grant free casts.
- **Project Image remains owner-lock safe.** Its retained queue entry is forced to one attempt even if configured higher, and entries after it are still dropped rather than delayed until the image expires.
- **F12 preset innates now recharge in place without a per-use ability re-grant.** An EEex quick-list listener restores only availability bit 0 on the consumed memorized entry, preserving every other flag and avoiding the `AddSpecialAbility` ability-gained feedback path. Generated `BFBT{slot}{preset}.SPL` files now contain only the opcode-402 dispatch. Initial grants and structural reconciliation remain unchanged. (#64)
- **The new recharge listener is bounded to the matching party portrait and the engine's single innate memorization container.** Copied Project Image/Simulacrum innates remain excluded, listener registration is idempotent across new and legacy module reloads, and `BFBTRM` remains responsible for missing grants and duplicate/orphan cleanup without restoring opcode 171.

### Persistence
- **Config schema v9 stores bounded repeat counts in both party and summon spell entries.** v8 saves migrate lazily across both subtrees, while missing, non-integer, non-finite, or out-of-range values reset to R1. Downgrading a save after schema v9 has written it is unsupported.

### Testing
- Added automated runtime compatibility and queue coverage for schema migration, strict normalization, target-major and AoE expansion, spell-use and active-effect rechecks, Quick Cast, variants, late summons, cancellation, and Project Image safety. Dedicated UI tests cover wrapping, party/summon write routing, menu bindings, and minimum-size geometry. Innate recharge coverage checks all 48 generated preset spells, all 48 remover effects, flag preservation, duplicate handling, listener reloads, rejection paths, and every preset-execution outcome. The full pytest suite passes (195 tests).

## v1.6.2-alpha (2026-08-19)

### Improved
- **The Add Spell picker now surfaces spells with the most currently available casts first.** Previously removed spells retain recovery precedence; within each group, spells sort by available count descending, then localized name and resource reference for deterministic ties. Known spells with zero available casts remain selectable. Preset priority and cast order are unchanged. (#63)

### Testing
- Added an in-game `SpellPickerSort` phase covering recovery precedence, descending counts, nil-as-zero handling, localized-name ordering, deterministic resource-reference ties, and exact ties. The full automated suite passes, and the picker behavior was verified live on BG2:EE 2.6.6.0 with EEex v1.2.0.

## v1.6.1-alpha (2026-07-20)

### Compatibility
- **Restored EEex v0.11.0-alpha support with full BuffBot feature parity.** EEex v1 remains recommended. The installer now detects the EEex bootstrap, required Lua API, and one complete old or new script layout instead of relying on version-specific WeiDU component IDs.
- **LuaJIT setup follows the detected EEex layout.** BuffBot recognizes the legacy `5.1` loader used by v0.11 and the `5.1-LuaJIT` loader used by v1, while validating and repairing incomplete loader state when the required files are available.
- **Save downgrade boundary.** Downgrading an arbitrary save to v0.11 after EEex v1 and other EEex mods have written it is unsupported.

### Safety
- **Marshal-safe, non-mutating persistence export.** BuffBot now exports a sanitized copy of its saved configuration, converting booleans and dropping unsupported values, keys, and cyclic branches without modifying the live UDAux table.
- **Checked EEex callback boundaries.** BuffBot-owned event callbacks now contain Lua errors, preserve successful return values, and deduplicate repeated diagnostics instead of allowing failures to propagate through EEex.

### Testing
- **Synthetic installer coverage now exercises v0.11 and v1 acceptance, with v0.10 explicitly serving as the rejection floor.** The matrix also covers incomplete and ambiguous layouts, LuaJIT activation and repair, rollback, uninstall, and component-number independence.

## v1.6.0-alpha (2026-07-19)

### Added
- **Allied summons and clones can now cast BuffBot presets.** Project Images, Simulacra, and other allied non-party spellcasters with castable spellbooks appear in a new **Summons** view. Each stable summon identity has its own per-preset spell selection, targets, priority order, and Quick Cast setting. Use **Cast (this summon)** for a standalone run; configured live summons also join **Cast All** automatically.
- **Mid-run late join.** A summon created by an active party preset can attach to that same run as soon as it finishes spawning. Verified live with Imoen casting Project Image: the image joined, cast Stoneskin and Strength from its own preset, and the run completed with 3/3 casts and no skips.
- **Clone preset seeding.** Opening a clone identity for the first time seeds its preset from the owner's same-index preset, filtered to spells the live clone can cast. Subsequent edits belong to the summon identity and persist in the protagonist's save data.

### Safety and compatibility
- **Project Image owner-lock protection.** The engine prevents a Project Image's owner from acting while the image exists; queued actions otherwise become delayed "zombie casts" after expiry. BuffBot skips already-locked owners and drops owner entries ordered after a Project Image cast without reordering the user's priorities.
- Summon detection is structural and mod-friendly: alive, allied (`EA` 2–30), not a party portrait, and possessing a castable spellbook. Object IDs are resolved fresh by ID + name before every action, allegiance is revalidated, and vanished summons complete their chains cleanly instead of waiting for the watchdog.
- Multiplayer summon support is conservative pending a two-machine probe: clones join only when their owner is locally controlled; ownerless summons use the host-control heuristic. Set `[BuffBot] SummonsJoinCast = 0` in `baldur.ini` to disable automatic summon participation.

### Persistence
- **Config schema v8** adds per-identity summon presets under the protagonist's `summons` table. Existing saves upgrade lazily on first access. Downgrading a save after it has been written by schema v8 is unsupported.

### Known limitation
- Copied BuffBot F12 innates on clones do not route reliably to the clone and are deferred to follow-up work (#60). Configure and cast summons through the Summons view or let them join Cast All.

## v1.5.0-alpha (2026-07-05)

### Added
- **Multiplayer support — BuffBot no longer hangs on "casting" and only buffs the characters you control** (reported by Jester on Discord). In multiplayer each player controls a subset of the party. BuffBot queues each cast as `SpellRES(...)` + `EEex_LuaAction("BfBot.Exec._Advance(slot)")` on the caster's action list — but `EEex_Action_QueueResponseStringOnAIBase` inserts into the **local, non-networked** copy of that list (`virtual_InsertAction`). A character controlled by another player never runs that chain, so its `_Advance` callback never fires, `_activeCasters` never reaches 0, and the status stayed stuck on "casting" forever. Two-part fix:
  - **Caster filter (`BfBot.Mp.IsLocallyControlled`)**: BuffBot now only issues casts to characters the local machine controls. A character is locally controlled iff its entry in the engine control map (`CInfGame.m_multiPlayerSettings.m_pnCharacterControlledByPlayer`, indexed by join order) equals this machine's `CNetwork.m_idLocalPlayer` — the DirectPlay player **ID**, verified in-game (the player *number* `m_nLocalPlayer` does **not** match). Single-player short-circuits on `m_bConnectionEstablished == 0`, so single-player behavior is unchanged. All engine reads are `pcall`-guarded and degrade to "controllable" on any failure. Applied at all three caster-enumeration sites (`BuildQueueFromPreset`, `BuildQueueForCharacter`, and the exec engine's `_BuildQueue` as a final guard); buff **targets** stay full-party, so you can still buff a teammate's character. Pressing "Cast <name>" on a character another player controls now shows a clear message instead of doing nothing.
  - **Control mode override** (`baldur.ini [BuffBot]`, per-machine): `MpControlMode = auto` (default, engine detection) | `manual` (`MpControlNames`, a comma-separated list of the characters you control) | `all` (disable filtering). The manual fallback covers any edge case where auto-detection misbehaves.

### Fixed
- **Watchdog: a stuck buff run can no longer lock the UI on "casting" forever.** `BfBot.Exec` now tracks forward progress in **game time** (`_lastProgressGameTime` from `m_worldTime.m_gameTime`, bumped on every queued cast and every advance); `_SafetyTick` force-completes a run that has made no progress across `_WATCHDOG_TIMEOUT_GAMETICKS` (~30s of game time) via a new `_ForceComplete`, which strips orphaned `BFBTCH` cheat buffs and resets to idle — re-resolving each sprite from its portrait slot so it never dereferences a freed `CGameSprite` (same safety discipline as the #38 stale-state recovery). Game time (not wall-clock) is deliberate: it **freezes while the game is paused**, so pausing mid-buff never trips the watchdog and kills a healthy run. This is the unconditional safety net beneath the multiplayer caster filter: even if a caster chain wedges for any reason, the UI recovers instead of stranding the player on the Stop button.

### Internal
- New module `BfBotMp.lua` (`BfBot.Mp`) hosts multiplayer control detection and `BfBot.Mp.Probe()`, a `pcall`-guarded diagnostic that dumps the engine's multiplayer ownership fields for host+client comparison. Registered in `M_BfBot`, `setup-buffbot.tp2`, and `tools/deploy.sh`.
- New in-game tests: `BfBot.Test.Watchdog()` (8 assertions) and `BfBot.Test.Mp()` (7 assertions), wired into `BfBot.Test.RunAll()`. Verified in a live BG2:EE multiplayer host session: auto-detection keeps the host's own party, and manual-mode simulation confirms the filter correctly splits a party by ownership.

## v1.4.1-alpha (2026-05-24)

### Fixed
- **Deleting a preset left an orphan F12 innate behind** (#47, reported by MrFishHead on Discord). `BfBot.Innate.Refresh`'s lightweight branch iterated only the **config's** preset list to add missing entries — it never iterated the **sprite's** known-innate list to remove BFBT entries whose preset had been deleted. After a `DeletePreset` call, `BFBT{slot}{deletedIdx}` stayed in the F12 menu indefinitely. Rather than patch the gap with another condition, the whole innate-grant subsystem was refactored: 3 helpers (`_HasInnate`, `_MaxAccumulation`, `_HasOrphans`), the heavy/light bifurcation, and the dead `Grant()` function are replaced by one pure planner `BfBot.Innate._PlanReconciliation(sprite, slot, config)` plus a thin `Refresh(slot)` orchestrator. One iterator walk diffs actual-vs-desired and either revokes-all+regrants on any mismatch (duplicate **or** orphan) or grants-missing-only on clean state. Also pulls an inline `AddSpecialAbility` loop out of `BfBotPer._CreateDefaultConfig` (was leaking innate-grant mechanics into the persistence layer) and guards against UDAux-write failure to prevent re-entry recursion. New `BfBot.Test.PlanReconciliation` suite has 9 cases including a synchronous end-to-end opcode-172 removal via `EEex_GameObject_ApplyEffect` that proves the cleanup mechanism actually removes orphans from the sprite's known-innate list (no manual integration test needed).
- **Presets 6, 7, and 8 showed "Invalid: <number>" as their F12 innate name** (#48). When `MAX_PRESETS` went from 5 to 8 in `a51804e`, the WeiDU installer was not updated — only strrefs 1-5 were registered, and the Lua side used `_baseStrref + (preset - 1)` arithmetic that assumed contiguity. `setup-buffbot.tp2` now registers all 8 strrefs and writes each as its own line in `bfbot_strrefs.txt`; Lua reads them as an array indexed by preset. WeiDU does not guarantee contiguous strrefs across upgrades (existing strings keep their old strrefs while new ones get appended), so the array approach is more robust than the old arithmetic.

## v1.4.0-alpha (2026-05-21)

### Changed
- **EEex v1.0.0+ is now required.** BuffBot's tp2 fails fast on older EEex via a new `REQUIRE_PREDICATE (FILE_EXISTS ~EEex_scripts/EEex_Sprite.lua~)` — v1.0.0 moved EEex's Lua scripts from `EEex/` to game-root `EEex_scripts/`, making that path a reliable version marker. Pre-v1.0.0 installs hit a clear error message instead of silently breaking at runtime against API changes (the old iterator pattern, `EEex_Sprite_LuaHook_OnAfterEffectListUnmarshalled` hook, etc.) Upgrade EEex from https://github.com/Bubb13/EEex/releases before installing.
- **Innate grant migrated from polling to event-driven** — `BfBot.Innate.Init` now registers `EEex_Sprite_AddLoadedListener` so innates are granted/refreshed the moment each party sprite finishes loading (new game, save load, area transition, party join). The listener fires from `EEex_Sprite_LuaHook_OnAfterEffectListUnmarshalled` — i.e. after marshal restoration, so `EEex_GetUDAux` already has the user's saved config when `Refresh` queries it. Replaces the legacy one-shot `_startupCleanupDone` polling in `BfBot.Exec._SafetyTick` (which waited up to 2 seconds after world-screen entry before granting). Self-heals old accumulation via the existing `Refresh` bifurcation; new-joiner innates now grant on the next load tick instead of after the next safety-tick window.

### Removed
- **`BfBot.Persist._SanitizeValues`** — booleans-to-0/1 sanitizer that protected pre-v1.0.0 EEex marshal handlers from crashes. EEex v1.0.0 marshal handles booleans natively, so the sanitize call sites in `_ValidateConfig` and the export/import path are gone. BuffBot's schema continues to use integer 0/1 by design (consistency, avoids Lua's `0 == false` pitfalls), and `_hasBooleans` schema-consistency checks in the test suite stay in place.

### Internal
- README: Requirements section updated to "EEex v1.0.0+, any tier" with a collapsible explainer covering how BuffBot's installer activates LuaJIT on Minimal/Full tiers. Removed the stale v1.3.9 update banner.

## v1.3.16-alpha (2026-05-17)

### Fixed
- **Character tabs and the Cast button showed raw `^0xRRGGBBAA<NAME>` text** when [Tweaks Anthology's "Colorize NPC Names and Tooltips"](https://gibberlings3.github.io/Documentation/readmes/readme-cdtweaks.html) component is installed. cdtweaks rewrites NPC name strrefs to wrap them in IE color escapes (`^0xAABBGGRR<name>^-`). The engine's main renderer parses the escape; `text lua "..."` bindings in `.menu` files do not, so the prefix leaked as literal text in BuffBot's tabs, buttons, and target picker. The protagonist was unaffected because player-typed names are not strref-based. `BfBot._GetName` now strips the escape unconditionally via a new `BfBot._StripColorEscape` helper (no-op on installs without cdtweaks). Schema migration v6 → v7 walks all `preset.spells[*].tgt` entries and strips the prefix from previously-saved target names too — existing configs self-heal on first load. 13 new test assertions in `BfBot.Test.NameStrip` cover full prefix+suffix wraps, lowercase-hex variants, mid-string, multi-word names, single tgt + table tgt + `'s'`/`'p'` sentinels.

- **Save loads spammed "ability granted" toasts; preset create/delete froze the game for ~10 seconds, sometimes crashed.** All three symptoms shared a root cause: `BfBot.Innate.Revoke` queued **50 × `ReallyForceSpellRES("BFBTRM", Myself)`** per slot regardless of need (= 300 queued BCS actions per `RefreshAll`). The 50× was scaffolding from the v1.3.9-alpha legacy-migration cleanup and had become permanent overhead. Worse, `BfBot.Innate._HasInnate` was using the wrong EEex iterator pattern (`iter:hasNext()` instead of `for ... in iter`), the error was silently swallowed by `pcall`, and the function always returned `false` — so `Grant()` re-added every BFBT innate on every save load, accumulating duplicates that the 50× revoke then had to clean up. Two fixes:
  - New `BfBot.Innate._MaxAccumulation(sprite)` counts actual BFBT duplicates via the correct for-style iterator; `Revoke` now queues only `count + 1` passes (capped at 50). On clean saves: 0 passes. Iterator pattern in `_HasInnate` and the `BfBot.Test.Innate` diagnostic corrected.
  - `BfBot.Innate.Refresh` bifurcates: when accumulation > 1, queue revoke then **unconditionally** queue re-grants (revokes will clear before grants run); when accumulation ≤ 1, skip revoke and only grant the missing ones. Prevents the race where `_HasInnate` would be checked while revokes were still pending in the BCS queue (which would suppress the grant).

### Internal
- `tools/deploy.sh` now honors `BGEE_DIR` env var over `tools/deploy.conf`, so `BGEE_DIR=… bash tools/deploy.sh` targets a test install without editing the conf file.
- `.gitattributes` pins `*.sh` to LF endings, preventing `core.autocrlf=true` on Windows from breaking `bash tools/deploy.sh` after fresh checkouts.
- `tools/bump-version.sh` documents the `gh release create … --latest` flag and warns against `--prerelease` (every BuffBot release should be eligible for the GitHub "Latest" badge).

## v1.3.15-alpha (2026-04-30)

### Fixed
- **"Cast All" greyed out when the selected character has no preset spells** — the gate fed both action buttons via `BfBot.UI._CanCast()`, which only checked the current character's spell table. On characters with nothing configured for the active preset (e.g. Safana on a buff preset), Cast All was disabled even though other party members had spells in the same preset. Cast All now uses a new `BfBot.UI._CanCastAll()` that mirrors `BuildQueueFromPreset`'s cross-party scope: it falls through to the other portrait slots when the current character is empty. Cast Character keeps the original char-scoped gate.
- **Crash when pressing Stop after reloading a save mid-cast** (#38) — reported by sov_ on Discord. After loading a save while a buff queue was running, only the Stop button was enabled; clicking it triggered an access violation. `BfBot.Exec._casters[].sprite` cached `CGameSprite` userdata from the pre-reload party, and the post-reload save freed those C++ objects — calling `EEex_Action_QueueResponseStringOnAIBase` on the stale userdata segfaulted at the engine level (and `pcall` does not catch C++ access violations). Stop and `_Complete` now re-resolve the caster sprite from the current portrait slot in their cleanup loops, so they never dereference the freed pointer; `BFBTCR` is a no-op on targets without an active `BFBTCH`, so the cleanup is safe even when the slot now holds a different character. A new `_IsStateStale` heuristic compares cached caster names against the live portrait names and proactively hard-resets execution state from `_SafetyTick` when party composition changed across the reload, so the Cast / Cast Character buttons re-enable themselves on the next safety tick instead of leaving the user stuck pressing Stop. Covered by `BfBot.Test.StaleState` (8 assertions).

## v1.3.14-alpha (2026-04-28)

### Fixed
- **tp2 VERSION mismatch in v1.3.13-alpha** — the WeiDU `setup-buffbot.tp2` shipped with `VERSION ~v1.3.12-alpha~` despite the release being v1.3.13-alpha. Cosmetic only (visible in WeiDU install output, no functional impact), reported by Born2BSalty. Re-released as v1.3.14-alpha with the version line corrected and CI guards added so it can't happen again: `release.yml` now fails packaging if the release tag, tp2 VERSION, and `BfBot.VERSION` disagree, and a new `version-check.yml` fails every PR/push if the tp2 VERSION ≠ `v` + `BfBot.VERSION`. `tools/bump-version.sh` updates both files atomically.

## v1.3.13-alpha (2026-04-27)

### Added
- **Panel themes** — six selectable color schemes (Baldur's Gate 2 / Siege of Dragonspear / Baldur's Gate 1, each in light or dark mode) configurable in-game under a new "BuffBot" tab in the EEex Options menu. Theme switches apply live without reopening the panel. The default `bg2_light` preserves the v1.3.12 look pixel-for-pixel.
- **Text size scaling** — Small / Medium / Large in the same EEex Options tab. Title, spell-row text, list cells, and clickable text elements (Quick Cast, Reset) resize live. The character-tab and action-button captions stay at engine-default size — IE's BAM-button render path ignores `text.point` regardless of font, and Bubb's mods accept the same constraint.
- **EEex Options integration** — three settings (Dark Mode, Color Scheme, Text Size) under the new BuffBot tab. Persisted in `baldur.ini` under `[BuffBot]` as `Theme` (string) and `FontSize` (number).

### Fixed
- **Border PVRZ transparency on SOD / BG1 themes** — the new border PVRZs were generated from RGB-mode source PNGs with no alpha channel, so the 9-slice frame rendered an opaque white box around the panel. The PNG → PVRZ tool now chroma-keys white-ish backgrounds with a strict 240 threshold + corner flood-fill at 200, then zeros RGB on low-alpha pixels post-resize so DXT5 doesn't bleed white into antialiased edges.

## v1.3.12-alpha (2026-04-19)

### Fixed
- **Duration shown as "Inst" or "Perm" for spells with sub-spell delivery** (#33) — hierarchical spells like Prayer and Chaos of Battle deliver their real effects through opcode 146 (Cast Spell) into a sub-spell. The classifier was only reading the parent SPL, which had no timed effects of its own, so the duration column showed `Inst`. `BfBot.Class.GetDuration` now recurses into op=146 sub-spells (depth-limited, cycle-guarded) and reports the max duration across parent and children. Prayer now shows 30s, Chaos of Battle shows 60s, and the same pattern (including SR Barkskin) works correctly for duration.

## v1.3.11-alpha (2026-04-19)

### Added
- **Spell Position Lock** — pin a spell's row in a preset so it stays put when you press Sort by Duration. Locked spells also can't be reordered by Move Up/Down, and those buttons skip past locked rows when moving unlocked spells around. Click the new `[ ]` column on the right of the spell list to toggle — it flips to `[L]` in gold, and the spell name takes a warm gold-brown tint so locked rows are visible at a glance. Lock state persists in the save game (schema v6). Existing saves migrate automatically (`lock=0` for all pre-existing spells).

## v1.3.10-alpha (2026-04-18)

### Fixed
- **Remove button was not reversible** — once a spell was removed from the buff list, it was also hidden from the Add Spell picker, so an accidental Remove click had no recovery path. The picker now includes previously-excluded spells and sorts them to the top for easy undo. Clicking the spell in the picker flips the override back to "include" and auto-merge restores it to the preset.

## v1.3.9-alpha (2026-04-11)

### Fixed
- **CRITICAL: F12 innate ability accumulation** — each use of an F12 innate added a duplicate known spell entry via opcode 171 (Give Innate). Over time (and especially after resting), characters accumulated dozens of copies (37+ reported). This corrupts the CRE spell list and can crash the engine on rest.
  - **Root cause**: opcode 171 unconditionally adds to both the known AND memorized spell lists on every application. The "re-grant after cast" pattern creates unbounded accumulation.
  - **Fix**: removed opcode 171 from all BFBT SPLs. Replaced with opcode 172 (Remove Innate) for post-cast cleanup + Lua-side `AddSpecialAbility` re-grant with duplicate guard.
  - **Backwards compatible**: existing saves with accumulated innates are automatically cleaned up on first session load (one-time startup cleanup via `RefreshAll` with 50-pass `Revoke`).
  - All innate grant paths now check `_HasInnate` before calling `AddSpecialAbility` to prevent future duplicates.

## v1.3.8-alpha (2026-04-11)

### Fixed
- **WeiDU packaging** — moved `setup-buffbot.tp2` inside the `buffbot/` mod folder (standard convention). Fixes compatibility with mod managers and automated installers (BiG World Setup, Project Infinity, etc.) that expect the tp2 inside the mod folder.

## v1.3.7-alpha (2026-04-10)

### Added
- **Sort by Duration button** — one-click reorder of the current preset's spell list by duration (permanent > long > short > instant). Persists immediately. Available in both normal and variant button layouts.

## v1.3.4-alpha (2026-04-08)

### Added
- **Movable panel** -- drag the title bar to reposition the config panel (#24)
- **Resizable panel** -- drag the bottom-right corner to resize (#24)
- **Reset Layout button** -- restores default 80%-centered panel
- Panel position/size persisted to baldur.ini across sessions
- Screen clamping on resolution change

## v1.3.3-alpha (2026-04-06)

### Bug Fix
- Panel rendering broken on ultrawide / non-standard resolutions (#25) — parchment background MOS was a fixed 2048x1152 image, leaving a black gap on ultrawides (3440x1440+). Now generates the MOS at runtime by tiling existing PVRZ blocks to match the actual screen size. Also handles resolution changes mid-session.

## v1.3.2-alpha (2026-04-06)

### Bug Fix
- LuaJIT auto-installer was never actually installing LuaJIT — `INDEX_BUFFER` matched a documentation comment in `InfinityLoader.ini` instead of the actual setting, causing the component to always skip with "LuaJIT is already active"
- Replaced with `COUNT_REGEXP_INSTANCES` using `^` line anchor to match only actual INI setting lines
- Verified working on both EEex stable (v0.11.0-alpha) and devel branches

## v1.3.1-alpha (2026-04-05)

### Installer
- LuaJIT auto-detection and installation — BuffBot installer now checks for EEex LuaJIT and installs it from EEex's own files if missing
- Fixes crash on EEex devel branch when LuaJIT component not selected (`io` global nil at BfBotInn.lua:12)

### Runtime
- Graceful degradation without LuaJIT — core features (scanning, config, casting) work; F12 innates, Quick Cast, Export/Import, and logging disabled with clear warning message

## v1.3.0-alpha (2026-04-02)

### Features
- Subwindow selection spells (opcode 214) — variant picker for spells like Protection from Elemental Energy (#20)
  - Auto-detects opcode 214 in spell feature blocks, parses the referenced 2DA for variant sub-spells
  - Variant picker sub-menu: select which sub-spell (Fire, Cold, Electricity, Acid, etc.) to cast
  - Enable gate: cannot enable a variant spell without selecting a variant first
  - Execution engine consumes parent spell slot via `m_flags` manipulation, casts variant directly via `ReallyForceSpellRES` — no subwindow ever opens
  - Active buff skip detection uses variant resref (the variant produces the buff effects)
  - Safety skip for variant spells with no variant configured
  - Dual button layout: variant spells show squeezed button row with Variant button; normal spells unchanged
  - 20 new tests (200+ total)

## v1.2.2-alpha (2026-03-27)

### Features
- Target picker redesign: ordered priority list with fallback chain (#18)
  - Click party members to assign cast priority (1st, 2nd, 3rd...) — skip detection falls through to next target
  - "All Party" populates all members in portrait order for reordering
  - Move Up/Down buttons for priority reordering within the picker
  - Self-only and AoE spells locked to appropriate target by default, with "Unlock Targeting" override for modded spells
  - Name-based target storage — targets survive party rearrangement (old slot-based saves converted automatically)
  - `tgtUnlock` per-spell field for overriding targeting type lock

## v1.2.1-alpha (2026-03-27)

### Bug Fixes
- **CRITICAL**: Fix innate ability accumulation that corrupted save files and crashed on rest
  - `RemoveSpellRES` silently fails when queued (not in INSTANT.IDS) — innates were never removed
  - Each preset refresh added new innates without removing old ones, causing 3x+ accumulation
  - Bloated spell lists corrupted CRE data, causing NULL pointer crash during rest
  - Fix: new `BFBTRM.SPL` with opcode 172 (Remove Innate) applied via `ReallyForceSpellRES`
  - Existing accumulated innates cleaned up automatically (5-pass revoke on next refresh)

## v1.2.0-alpha (2026-03-19)

### Features
- Scanner refactor: known spells iterators as primary catalog source instead of GetQuickButtons (#17)
  - All known spells now visible (including exhausted/unmemorized) — no more disappearing spells
  - Spell Revisions strref 9999999 handled correctly (names display properly)
  - Scan entries include `isAoE` and `isSelfOnly` targeting flags (preparation for #18)
  - Simplified architecture: 394 → 254 lines, removed 3 dead code paths

### Bug Fixes
- F12 innate abilities no longer display "panic" on Lua errors — BFBOTGO wrapped in pcall (#9)
  - Self-healing: stale party slot detection triggers automatic RefreshAll
  - Errors logged to `buffbot_innate.log` for debugging
- Exhausted spells (0 remaining slots) now show name and icon in spell list (#8)

## v1.1.0-alpha (2026-03-08)

### Features
- Custom leather+brass panel border using EEex's 9-slice rendering system
- Parchment texture background for main panel and all popup sub-menus (target picker, rename, spell picker, import)
- Text colors updated for parchment readability

### Installer
- WeiDU installer now copies visual assets (MOS, PVRZ) alongside Lua/menu files

## v1.0.0-alpha (2026-03-08)

Initial public alpha release.

### Features
- Dynamic spellbook scanning — discovers buff spells from all sources (memorized, innate, HLAs, kit abilities) in real time
- In-game config panel with per-character tabs, scrollable spell list, target assignment, priority ordering
- Up to 8 independent presets per character with create/rename/delete
- Parallel per-caster execution engine with active buff skip detection (SPLSTATE + effect list)
- Quick Cast mode — per-preset 3-state toggle (Off / Long only / All) for instant casting via Improved Alacrity
- F12 innate abilities — per-preset innate in each character's special abilities
- Manual spell override — "Add Spell" picker to include non-buff spells, "Remove" to exclude false positives
- Config export/import — export a character's full config to a file, import onto any character across saves or between players
- Save game persistence via EEex marshal handlers
- Works with SCS, Spell Revisions, kit mods, and other spell-adding mods automatically
- 129 automated tests

### Known Limitations
- Innate ability icons are placeholder (Stoneskin icon)
- Panel visual design is functional but unpolished
- Spell Revisions sub-spell pattern (Barkskin, Dispelling Screen) may need manual override via "Add Spell"
- Export/import directory listing uses Windows `dir /b` command (no macOS/Linux support yet)
