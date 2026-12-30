# Step 4: the Watch follows the iPhone (plan for review, no code yet)

Base: lamaral `a1d0f2ef`, branch `freya-link/step4-follow`. The switch (`freyaTogetherProvider`) stays **off**; turning it
on is its own PR. Design source: health `runbooks/freya-phone-watch-interaction-REVIEW.md` §4.1–§4.3, and PROTOCOL §8
as built in steps 2–3c.

## Goal
When gym mode runs on the iPhone and the Watch is reachable, the Watch shows the phone's current set and rest. It taps
at rest start, at rest end and on every log. It can log, adjust, skip a rest, add 30 s and pick a set. Each of those
goes to the phone as a command, and the phone stays the only writer. The Watch's HealthKit session gives the one
Health workout, with heart rate and the phone's start time.

## Limits
- With the switch off, nothing changes for users. The phone never sends a `live`, so the Watch never follows. The
  Watch code ships inert.
- Follow mode never writes an importer event (`session_open`, `log`, …) and never touches `EventQueue`. This is the
  rule that keeps a set from being written twice: a followed set exists only as a command.
- Watch alone and Phone alone stay as they are today.
- No mirroring (rank 16), no hiding of the phone's forwarded rest notification before T1 passes, no phone chip UI
  (it belongs to the switch PR).

## How the Watch follows
**Entering follow mode.**
- The phone writes the first `live` (context and message) **before** `startWatchApp`, so the Watch usually has it at
  launch.
- `handle(_ workoutConfiguration:)`:
  - Own workout running → keep it, as today.
  - A usable `live` arrives within 5 s (context or message) → follow it. "Usable" means: this copy's owner, phase not
    `ended`, and not a session the Watch already left or saw end.
  - Nothing usable within 5 s → today's `startToday()` (Watch alone). An old phone build, or the switch off, lands
    here.
- Hoje shows **"Treino no iPhone · Acompanhar"** in place of `Iniciar treino` when the context holds a usable `live`
  received in the last 20 min and no workout runs on the Watch. Tapping it follows.

**State.** A new Core type, `FollowState`, is host-tested and persisted as `follow.json` (`untilFirstUnlock`), written
before every send. It holds:
- owner, sessionId, routineId, dayId, workoutStart;
- the last accepted `live`, `highestSent`, and the commands not yet covered by a `live`;
- the known rest `endsAt`s, the last contact, the ids already left or ended, and a mode: `following` or `dropped`.

**Showing it.**
- `Follow.display(state, copy) -> SessionState` builds the pages from the copy's day (same `Page` model), so
  `SessionView` and its screens are reused, not copied.
- It sets the current page from `live.setKey` (the next set on a rest or an overview), done from `live.done`, and the
  draft from `live.draft`.
- If the copy lacks that day (stale copy), the display has only the phone's set. Logging works, but there is no local
  next set.
- `RootView`: follow mode shows `SessionView` on the display, and the actions are routed to Follow.

**Actions (watch → phone, each one command, both channels):**
- **log:** `cmd log` with `setKey`, `values` and `at`; the page is marked done locally and a `.success` tap plays (or
  `.start` when a rest begins).
- **skipRest / +30 s:** applied locally first (alert moved or cancelled), then `cmd skipRest` / `addRest` naming the
  rest's `endsAt`. The old `endsAt` stays known.
- **Swipe / pick a set:** `cmd select`. Gym mode opens it.
- **Pause:** stays on the Watch (HealthKit pause only); no command (gym mode has no pause).
- **Encerrar** on the Watch while following = stop following:
  - the HealthKit summary works as today (Salvar / Não salvar);
  - the session id goes to the left ids, so its later `live`s are ignored;
  - the phone sees no reply and carries on alone.
- **Sending:** `sendMessage` with a reply, **and** `transferUserInfo(["freya_cmd": json])`. The phone already drops a
  repeat by `seq`.

**The phone's replies and `live`s.**
- A `live` of the followed session is accepted only when `lastSeq ≥ highestSent`. An older one (for example the
  context backup) is ignored, so the Watch never jumps back.
- An accepted `live` clears the commands it covers, sets the rest clock to the phone's, and refreshes the last
  contact.
- **seq (reviewer's requirement 1):** next = `max(highestSent, live.lastSeq, highest freya_cmd seq of this session
  still in outstandingUserInfoTransfers) + 1`.
  - So a Watch that lost `follow.json`, or joins a session whose seqs another follow already used, continues from the
    phone's count.
  - It never reuses a seq still in flight; the phone would drop the second set as a repeat.
- **New session id from the phone (reviewer's requirement 2).** A `live` with a new id, the same owner, routine and
  day, while following and before an `end` → the Watch switches to the new id.
  - Its seq restarts from that `live.lastSeq`.
  - The HealthKit workout goes on.
  - Commands still waiting under the old id are not re-keyed (the phone may have applied them). They travel as they
    are, and the phone sends another session's `log` to Revisar (Manter / Descartar): not lost, not doubled.
- **A `live` of another routine or day** while following means the phone moved to another workout. The Watch:
  - saves the current HealthKit workout, ending it at the last contact;
  - then follows the new one in a new HealthKit workout;
  - deletes that saved workout if a late `end` with discard arrives for it (an app may delete its own samples).
- **The Watch's own workout running:** it answers the phone's `live` and `status` with a `live` of its own session
  (built from its `SessionState`). The phone then stops ("Treino em andamento no relógio"). It ignores the phone's
  `end`.

**Rest and taps.**
- A `live` rest with `endsAt` more than 2 s ahead becomes a known rest. The Watch schedules `RestAlert` for it (its
  system notification survives a kill) and the in-app tap. A rest already over is ignored.
- Taps: `.start` at a new rest, `.notification` at its end, `.success` on a log with no rest, from either device.
- `alertAt` and `scheduleRest` get a variant that takes an `endsAt` (today they take a `SessionState`).

**Link drop** (no reply, or `isReachable` false): mode `dropped`.
- The Watch keeps the last state and still taps at the known `endsAt`.
- A set logged then starts a local rest by `RestRule.seconds` from the copy, and the next planned set shows after it.
- The commands wait with their seqs. On return, the phone applies them in order, and the first `live` that covers
  them takes the rest clock back.

**End.**
- An `end` for the followed id arrives by message, context or userInfo; the first copy counts.
- The Watch then finishes the workout (`save` → finish, else discard), ending it at `endedAt`, and clears
  `follow.json`. An `end` for any other id is ignored.
- **No contact for 20 min:**
  - if the phone is reachable, the Watch sends `status`;
  - otherwise it shows "Treino no iPhone terminou?" with Salvar, Descartar and Continuar, plus one notification tap.
  - After 60 min with no answer, it saves the workout, ending it at the last contact.

**Restart and recovery.**
- `Recovery.decide` gets the follow state. A recovered HealthKit session with `follow.json` → resume following (today
  it would be `endOrphan`).
- Without a recovered session, it waits the grace period and restarts the session with its start set to
  `workoutStart`, as Watch alone does.

**Wipe or another owner.**
- A `wipe` stops following. The workout is discarded and the waiting commands go: they belong to the old account,
  and the phone's confirmed logout already closed its side.
- A `live` of another owner is ignored. Without a copy there is no owner to match, so nothing is followed.

**Context.** The phone's context has up to three keys: `freya` (copy or wipe), `freya_live` and `freya_end`. Today
the Watch drops any context with more than one key. It will parse each key on its own, so a bad `live` never costs
the copy.

## Phone changes in this step (switch still off)
1. `live` gains `workoutStart` (int ms, same range as rest ends), on both sides and in the fixtures. It is added
   before any app reads v2, as `unsent` was. The Watch needs it to set its HealthKit workout's start to the phone's.
   *Decision for review:* the alternative is the time `handle()` ran, which is wrong for a rejoin after a restart.
2. The first `live` goes out before `startWatchApp`.
3. **Leftover a:** `_onGym` updates the plan before it registers the rows. Today a row for a set that isn't in the old
   plan is skipped, and since `phoneRows` was already updated, it is never tried again.
4. **Leftover b:**
   - The fault: a set saved while the link takes more than 10 s to open goes through `addLocalDrift`, whose
     `_sessionIdFor` can pick or create another session than the link's id (chosen earlier in `_open`, row not yet
     created). The workout is split in two.
   - The fix: `_open` publishes the id as soon as it is chosen. `freyaLinkWrite`'s timeout path then creates that
     workout session row (`ensureSession`) and saves the set with that id.
   - Before an id is chosen (still waiting for the backend), the set picks its session as today. `_idFor` then
     takes that set's session id first, so the link joins it.

## Failure cases (no set lost or doubled)
| Case | Outcome |
|---|---|
| A command lost on one channel | The other delivers it |
| Both channels deliver | The phone drops the repeat by `seq` |
| The same set logged on both devices | One row, later values win (step 3b) |
| The Watch logs during a drop | Queued in order; applied on return; a stale `live` is ignored meanwhile |
| The Watch app is killed or crashes | `follow.json` (written before each send) and the HealthKit recovery resume it |
| `follow.json` lost | Seq from `max(live.lastSeq, in-flight freya_cmd)`; no reuse of a seq in flight |
| The phone restarts and picks a new id | The Watch switches to it; old-id logs go to Revisar on the phone |
| A command after the phone ended the session | Revisar (step 3a) |
| The `end` is lost | 20 min: `status` or the prompt; 60 min: saved, ending at the last contact |
| The Watch runs its own workout | It is kept; the phone stops; its sets go through the importer as today |
| A `live` of another owner, or of a session left or ended | Ignored |
| A wipe while following | Follow stops, the workout is discarded, the commands go |
| A set saved while the link opens slowly | Same workout session (leftover b) |
| A row outside the old plan | Registered after the plan update (leftover a) |

## Tests
Every new test is seen failing with its fix removed (mutation run), as in steps 3a–3c.
- **Swift host tests** (`test/lamaral/watch/swift/follow_test.swift`, run by `swift` in `test.sh`):
  - entering or not entering follow mode (5 s window, owner, ended or left ids);
  - the `live` acceptance rule;
  - the seq rule, including outstanding transfers and a lost state;
  - the new-id switch, and another day ending the HealthKit workout;
  - the display from the copy, and without that day;
  - actions → commands (fields per op, both channels);
  - local rest while dropped; known rests and the 2 s rule;
  - `end` for the followed and for other ids; the 20 and 60 min timeouts;
  - recovery with `follow.json`; a wipe; the context with three keys;
  - "no `EventQueue` entry in follow mode", checked after every action.
- **Dart:** `workoutStart` in `link.dart` and the fixtures (both parsers read the same golden files); the first `live`
  before `startWatchApp`; leftovers a and b in `gym_link_test`.
- The full run of `test.sh all`, with `MIN_PASSED` raised.

## What a real iPhone + Watch test must show (Ultra, a local build with the switch on, not TestFlight)
1. Gym mode started on the phone → the Watch follows within a few seconds, and the HealthKit session runs with the
   wrist down.
2. A set logged on the phone → the Watch moves and taps at rest start and rest end, wrist down (T1).
3. A set logged on the Watch → exactly one row on the phone, and the phone moves.
4. Airplane mode on the phone, two sets on the Watch, airplane mode off → both rows, once, in order; the Watch doesn't
   jump back.
5. The phone app force-quit before the first set, then reopened (new id) → the Watch switches, and the next Watch set
   lands in the new session.
6. The Watch app killed mid-workout → it comes back following, and the next set isn't dropped.
7. Finish on the phone with Salvar → one Health workout with heart rate, starting at the phone's start; Não salvar →
   none.
8. The phone force-quit for good → the prompt at 20 min; untouched, saved at 60 min, ending at the last contact.
9. A workout started on the Watch first, then gym mode → the Watch keeps its own, and the phone stops sending.
10. No set is doubled or missing after any of the above (compare the phone's rows with what was tapped).

## Files
- **Watch:**
  - `FreyaWatchCore/` `Follow.swift` (new), plus changes to `Link.swift`, `Session.swift` (Recovery, rest variant),
    `Home.swift` (Acompanhar) and `Protocol.swift` (context keys);
  - `FreyaWatch/` `AppModel.swift`, `Connectivity.swift` (`didReceiveMessage` with a reply, three-key context,
    `freya_cmd`/`freya_end` userInfo), `FreyaWatchApp.swift` (`handle`, `RootView`), `HomeView.swift`,
    `SessionView.swift` (action routing only) and `Localizable.xcstrings`.
- **Phone:** `lib/lamaral/watch/link.dart` and `gym_link.dart`, `test/lamaral/watch/fixtures/link_*.json`, and the
  watch tests.
- **Docs and tooling:** `PROTOCOL.md` and `tool/lamaral/test.sh` (`MIN_PASSED`).
- **Shared with `claude/sleepy-wright-aix9ch`:** only `tool/lamaral/test.sh`, the one `MIN_PASSED` line. That branch
  changes `lib/lamaral/gym_ui/**`, `tool/lamaral/patches/90_gym_ui.py` and `tool/lamaral/checks/gym_ui.sh`; this
  plan touches none of them.
- If the review wants the phone chip in this step, it lands in `lib/lamaral/gym_ui`, and the files would need
  agreeing with that branch first.

## For review: decisions I made
1. **`workoutStart` in `live`** (above).
2. **The 5 s window in `handle()`** before falling back to Watch alone. Apple documents no deadline for starting the
   session after `handle()`; the device test checks it.
3. **Watch Encerrar while following stops following**, not the phone's workout; the phone leads the finish.
4. **Old-id commands after a new id go to Revisar**, not re-keyed: re-keying could double a set the phone already
   applied.
5. **Another routine or day while following** saves the current HealthKit workout, ending it at the last contact,
   rather than waiting for its `end`.
