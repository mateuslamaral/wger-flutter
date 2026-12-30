# Step 4: the Watch follows the iPhone (plan, revision 2; no code yet)

Base: lamaral `a1d0f2ef`, branch `freya-link/step4-follow`. The switch (`freyaTogetherProvider`) stays **off**; turning it
on is its own PR. Design source: health `runbooks/freya-phone-watch-interaction-REVIEW.md` §4.1–§4.3, and PROTOCOL §8
as built in steps 2–3c.

Revision 2 takes in the review of revision 1 (`383d1ace`): its 11 changes, the answers to my 5 decisions, and the
smaller points. The table at the end maps each review point to where it landed.

## Goal
When gym mode runs on the iPhone, the Watch shows the phone's current exercise, set and rest. It taps at rest start, at
rest end and on every log. It can log, adjust, skip a rest, add 30 s and pick a set. Each of those goes to the phone as
a command, and the phone stays the only writer. The Watch's HealthKit session gives the one Health workout, with heart
rate and the phone's start time.

## Limits
- With the switch off, nothing changes for users. The phone never sends a `live` and never marks a start as led, so
  the Watch never follows. The Watch code ships inert.
- Follow mode never writes an importer event (`session_open`, `log`, …) and never adds to `EventQueue`. A followed set
  exists only as a command.
- Watch alone and Phone alone stay as they are today.
- No mirroring (rank 16), no hiding of the phone's forwarded rest notification before T1 passes, no phone chip UI
  (it belongs to the switch PR).

## When the phone leads
The phone leads only after **Começar treino**.
- On gym mode's start page it opens no link, sends no `live` and doesn't start the Watch.
- **Começar treino** sets `workoutStart`. Only then does the link open and call `startWatchApp`.
- A phone that stays 5 min on the start page leaves the Watch untouched.

After a phone restart the link opens only once gym mode's **restore has run**. It then looks up the saved session id
(`freya_link_session`) under the restored `workoutStart`. The same workout so keeps its id across a restart. A new id
should then only happen when the saved id is truly gone. For that case, see "New session id" below.

## Phone → Watch: what `live` carries (protocol additions)
No app reads v2 `live` yet, so fields can still be added, as `unsent` was:
- **`workoutStart`** (int ms): when Começar treino ran. The Watch's Health workout starts there.
- **`sentAt`** (int ms, phone clock): when this `live` was built. Per session, the Watch keeps the newest `sentAt`
  it accepted and ignores any `live` that isn't newer. A late message, an old context copy, or a resend that crossed a
  newer one can no longer move it back. `lastSeq` still has to cover the Watch's sent commands (below).
- **`exercise`** (string ≤ 120 or null): the name of the current set's exercise, as gym mode shows it. A swapped
  exercise shows its new name.

The parsers on both sides and the golden fixtures change together.

## How the Watch follows
**Entering: no waiting.**
- A led start is marked in the workout configuration. Gym mode's `startWatchApp` sends `locationType = .unknown`,
  while the existing start tile keeps `.indoor`. `HKWorkoutConfiguration` has no field of its own for this, and its
  activity type must stay strength training.
- `handle(_ workoutConfiguration:)`:
  - **A workout already running or ending** on the Watch → keep it, as today. If it is a followed workout, the phone's
    start is answered with that `live`.
  - **Led start:**
    1. Start the HealthKit session at once (`startActivity`), so the app stays alive with the wrist down.
    2. When the first usable `live` arrives, call `builder.beginCollection(withStart: live.workoutStart)`.
    3. Until then the screen shows "Aguardando o iPhone…". After 30 s with no `live`, it offers **"Treinar só no
       relógio"**, which never starts by itself.
    4. Tapping that turns the running HealthKit session into today's Watch-alone workout. "Voltar" ends the session
       without saving.
  - **Not led** (the start tile, an older phone build): today's `startToday()`.
- **Hoje** shows **"Treino no iPhone · Acompanhar"** instead of `Iniciar treino` when the context holds a usable `live`
  received in the last 20 min and nothing runs on the Watch.
  - Tapping it sends `status` first (when reachable), so it follows a fresh `live`, not the context's.
  - It also brings back a workout left by mistake with Encerrar. Tapping Acompanhar clears that session's "left" mark.
- **Already following:** the Action button, Hoje and a repeated `startWatchApp` (led or not) all bring the followed
  workout forward. None of them starts a second one. `StartRequest.decide` gets the follow state next to the
  `SessionState`.

**State.** `FollowState` is a new Core type, host-tested. It is saved as `follow.json` (`untilFirstUnlock`) and
written before every send. It holds:
- owner, sessionId, routineId, dayId and workoutStart;
- the last accepted `live` and its `sentAt`;
- `highestSent`, and the commands no `live` has covered yet;
- the known rest `endsAt`s and the last contact;
- the ids left with Encerrar;
- the phase: `waiting` (led start, no `live` yet), `following`, `dropped` or `ending(save, endedAt)`.

**Showing it.**
- `Follow.display(state, copy) -> SessionState` builds the pages from the copy's day (same `Page` model), so
  `SessionView` and its screens are reused, not copied.
- It sets the current page from `live.setKey` (the next set on a rest or an overview), done from `live.done`, the
  draft from `live.draft` and the title from `live.exercise`.
- **No `setKey`** (an overview with nothing left, the session page): the log button is hidden. The screen shows the
  exercise or "Treino no iPhone", plus the rest if one runs.
- **The copy lacks that day** (stale copy): the display has only the phone's set and exercise name. Logging works,
  but there is no local next set.

**Actions (watch → phone).**
- **log:** `cmd log` with `setKey`, `values` and `at`. The page is marked done locally, with a `.success` tap, or
  `.start` when a rest begins.
- **skipRest / +30 s:** applied locally first (alert moved or cancelled), then `cmd skipRest` / `addRest` naming the
  rest's `endsAt`. The old `endsAt` stays known.
- **Swipe / pick a set:** `cmd select`, by message only and only while reachable. A swipe while the phone is away is
  not queued, not resent and gets no seq: a late page change would only move the phone's screen backwards. `select`
  so never makes a seq gap.
- **Pause:** stays on the Watch (HealthKit pause only); no command (gym mode has no pause).
- **Encerrar** on the Watch while following **stops only the Watch**: Mateus decides whether it should do more; until
  then it does this.
  - The HealthKit summary works as today (Salvar / Não salvar).
  - The session id is marked "left", so its later `live`s are ignored.
  - The commands still waiting are kept and still sent (below).
  - The phone sees no reply and carries on alone. Acompanhar can bring it back.
- **Sending:** every command except `select` goes by `sendMessage` with a reply **and** by
  `transferUserInfo(["freya_cmd": json])`. The phone already drops a repeat by `seq`.

**Resending.** The Watch resends every command a `live` hasn't covered yet:
- by `sendMessage`, whenever a `live` of that session arrives with `lastSeq` below it, and when reachability returns;
- by a new `transferUserInfo`, after 24 h, for one no longer in `outstandingUserInfoTransfers`, as `resendDue` does
  for events.

**Waiting commands are kept until the phone covers them.**
- They outlive an `end`, Encerrar, a session switch, a restart and an expired login. The expired login also sends a
  wipe that is not full: that wipe stops following but keeps them.
- **Only a full wipe deletes them** (`scope: all`, the confirmed logout).
- They count in the unsent report: `QueueReport.count` and `live`/`idle` `unsent` add them to the queued events. So
  `Desligar relógio` and the logout warning show them.
- Commands of a session the phone has already closed land in Revisar on the phone (step 3a).

**The phone's `live`s.**
- **Accepted:** a `live` of the followed session is accepted only if its `sentAt` is newer than the last accepted
  one **and** its `lastSeq ≥ highestSent`.
- **Partly used:** one that fails only the `lastSeq` test still refreshes the timers and triggers the resend. Its set
  and rest are not used, so the Watch never jumps back.
- **Once accepted:** it clears the commands it covers, sets the rest clock to the phone's and refreshes the last
  contact.
- **seq:** next = `max(highestSent, live.lastSeq, the highest freya_cmd seq of this session still in
  outstandingUserInfoTransfers) + 1`. A Watch that lost `follow.json`, or joins a session another follow already
  used, continues from the phone's count. It never reuses a seq still in flight.
- **New session id** (same owner, while following or waiting):
  - It is the only thing that splits the Health workout. A new day or routine under the same id doesn't.
  - The Watch ends the current Health workout at its last contact. It **saves** it if a set was logged in it (on
    either device, per `live.done`), and **discards** it if not.
  - It then follows the new id in a new Health workout that starts at the new `workoutStart`. Seq restarts from that
    `live.lastSeq`.
  - **Old-id commands** still waiting are not re-keyed, since the phone may have applied them. They travel as they
    are, and the phone sends another session's `log` to Revisar. This is the fallback: the restore-first lookup above
    means a new id should rarely meet waiting commands.
- **Another routine or day under the same id** (step 3c keeps the id): the display follows `routineId`/`dayId`, and
  the Health workout goes on.
- **The Watch's own workout running:** it answers the phone's `live` and `status` with a `live` of its own session
  (built from its `SessionState`), and the phone stops ("Treino em andamento no relógio"). It ignores the phone's
  `end`.

**Rest and taps.**
- A `live` rest with `endsAt` more than 2 s ahead becomes a known rest. The Watch schedules `RestAlert` for it (its
  system notification survives a kill) and the in-app tap. A rest already over is ignored.
- Taps: `.start` at a new rest, `.notification` at its end, `.success` on a log with no rest, from either device.
- `alertAt` and `scheduleRest` get a variant that takes an `endsAt`.

**Link drop** (no reply, or `isReachable` false): phase `dropped`.
- The Watch keeps the last state and still taps at the known `endsAt`.
- A set logged then starts a local rest by `RestRule.seconds` from the copy, and the next planned set shows after it.
- The commands wait with their seqs. On return they are resent, the phone applies them in order, and the first `live`
  that covers them takes the rest clock back.

**End.**
- An `end` for the followed id may come by message, context or userInfo; the first copy counts. It moves the phase to
  **`ending(save, endedAt)`**, saved to `follow.json` before anything else.
- The Watch then finishes the workout (save → finish, else discard), ending it at `endedAt`.
- `follow.json` is cleared only once that succeeds. The waiting commands stay, in their own store.
- **No live HealthKit session** (the app was relaunched and recovery hasn't run): the `end` waits in `ending` for
  `recoverActiveWorkoutSession` and is carried out then.
  - If recovery finds no session after its grace period: with `save`, the Watch builds and saves the workout from the
    recorded start and `endedAt` (no heart rate). With discard, it simply clears.
  - A failed save stays in `ending` and is retried at the next launch and foreground. Nothing is cleared on a failure.
- An `end` for any other id is ignored.

**Timeouts.**
- The 20- and 60-minute timers restart on any Watch use (a tap on any follow screen) and on **any** `live` of the
  followed session, even one not accepted.
- At 20 min with no contact: if the phone is reachable, the Watch sends `status`. Otherwise it shows "Treino no iPhone
  terminou?" with Salvar, Descartar and Continuar, plus one notification tap. Continuar restarts both timers.
- At 60 min, it moves to `ending(save: true, endedAt: last contact)`.

**Restart and recovery.**
- `Recovery.decide` gets the follow state. A recovered HealthKit session with `follow.json` → resume in its phase
  (`following`, `dropped`, or carry out `ending`). Today it would be `endOrphan`.
- Without a recovered session, it waits the grace period, then restarts the session starting at `workoutStart`, as
  Watch alone does.

**Wipe or another owner.**
- **A wipe that is not full** (expired login, not opted in): following stops and the Health workout is saved, ending
  at the last contact if a set was logged, else discarded. The waiting commands stay.
- **A full wipe:** the workout is discarded and the waiting commands are deleted, with their transfers cancelled.
- A `live` of another owner is ignored. Without a copy there is no owner to match, so nothing is followed.

**Context.** The phone's context has up to three keys: `freya` (copy or wipe), `freya_live` and `freya_end`. Today
the Watch drops any context with more than one key. It will parse each key on its own, so a bad `live` never costs
the copy.

## Phone changes in this step (switch still off)
1. **`live` fields:** `workoutStart`, `sentAt` and `exercise`, in `link.dart`, the fixtures, `PROTOCOL.md` and the
   Swift parser.
2. **Começar treino starts the link.** No link, `live` or `startWatchApp` on the start page. `startWatchApp` sends
   the led marker.
3. **Opening after a restart:** the link opens only after gym mode's restore has run, then looks up the saved id
   under the restored `workoutStart`.
4. **Leftover a:** `_onGym` updates the plan before it registers the rows. Today a row for a set that isn't in the old
   plan is skipped, and since `phoneRows` was already updated, it is never tried again.
5. **Leftover b:**
   - The fault: a set saved while the link takes more than 10 s to open goes through `addLocalDrift`. Its
     `_sessionIdFor` can pick or create a session other than the link's id, so the workout splits in two.
   - The fix: `_open` publishes its id as soon as it is chosen. `freyaLinkWrite`'s timeout path then creates that
     workout session row (`ensureSession`) and saves the set with that id.
   - A set saved before an id is chosen picks its session as today, and `_idFor` takes that set's session id first.

## Failure cases (no set lost or doubled)
| Case | Outcome |
|---|---|
| A command lost on one channel | The other delivers it; uncovered ones are resent |
| Both channels deliver, or a resend crosses the first | The phone drops the repeat by `seq` |
| The same set logged on both devices | One row, later values win (step 3b) |
| The Watch logs while the phone is away for 25+ min | The commands are kept and resent, then applied in order on return; the timers don't end the workout while the Watch is used |
| A late or old `live` (context copy, crossed resend) | Ignored by `sentAt`; the Watch doesn't jump back |
| The Watch app is killed after a log, before the phone finishes | `follow.json` and the command store resume it; the log is resent until covered |
| `follow.json` lost | Seq from `max(live.lastSeq, in-flight freya_cmd)`; no reuse of a seq in flight |
| The phone restarts | Same id after the restore; with a new id, the Health workout splits (old one saved only if it had a set), and old-id logs go to Revisar |
| `end` while HealthKit isn't recovered yet | `ending` waits for recovery; cleared only after the save |
| A command after the phone ended the session, or after Encerrar | Kept, sent, Revisar on the phone (step 3a) |
| The `end` is lost | 20 min: `status` or the prompt; 60 min: saved, ending at the last contact |
| The phone sits 5 min on the start page | Nothing reaches the Watch |
| The Action button, Hoje or a second phone start while following | Brings the followed workout forward, no second workout |
| The Watch runs its own workout | It is kept; the phone stops; its sets go through the importer as today |
| An expired login with commands waiting | A non-full wipe: follow stops, commands kept and counted, Revisar on the phone after sign-in |
| The confirmed logout | A full wipe: workout discarded, commands deleted |
| A swipe while the phone is away | Not queued, no seq, no gap |
| An exercise swapped on the phone | `exercise` and the plan follow it; later Watch logs use the new exercise (step 3a `updatePlan`) |
| A set saved while the link opens slowly | Same workout session (leftover b) |
| A row outside the old plan | Registered after the plan update (leftover a) |

## Tests
Every new test is seen failing with its fix removed (mutation run), as in steps 3a–3c.
- **Swift host tests** (`test/lamaral/watch/swift/follow_test.swift`, run by `swift` in `test.sh`):
  - the led marker → `waiting`, a not-led start → `startToday`; "Treinar só no relógio" only by a tap;
  - `StartRequest` while following (Action button, Hoje, a repeated start);
  - Acompanhar: `status` first, and it clears a "left" mark;
  - `live` acceptance by `sentAt` and `lastSeq`, and the timer refresh from a `live` that wasn't accepted;
  - the seq rule (outstanding transfers, lost state) and the resend rule;
  - `select` never queued while unreachable;
  - commands kept through `end`, Encerrar, a not-full wipe and a restart; deleted only by a full wipe; counted in
    `QueueReport`/`unsent`;
  - a new id splits the Health workout (save vs discard by sets), a new day doesn't;
  - the display: from the copy, without that day, `exercise`, no `setKey` → no log button;
  - local rest while dropped; known rests and the 2 s rule;
  - `ending`: waits for recovery, retried after a failed save, cleared only on success;
  - the 20/60 min timers and what restarts them; recovery with `follow.json`; the three-key context;
  - "no `EventQueue` entry in follow mode", checked after every action.
- **Dart:**
  - the three new `live` fields in `link.dart` and the fixtures (both parsers read the same golden files);
  - no link before Começar treino; the led marker on `startWatchApp`;
  - the saved id read after the restore;
  - leftovers a and b in `gym_link_test`.
- The full run of `test.sh all`, with `MIN_PASSED` raised.

## What a real iPhone + Watch test must show (Ultra, a local build with the switch on, not TestFlight)
For every step, compare each tap on the Watch with three places: the phone's screen and rows, the server's logs and
sessions (after sync), and the Health app's workout. Each must show exactly the sets tapped, once, in the right
session.
1. Gym mode: 5 min on the start page → nothing on the Watch. Then Começar treino → the Watch follows within a few
   seconds, the HealthKit session runs with the wrist down, and the workout starts at the phone's start.
2. A set logged on the phone → the Watch moves, shows the exercise name and taps at rest start and rest end, wrist
   down (T1).
3. A set logged on the Watch → exactly one row on the phone, and the phone moves.
4. The phone away (airplane mode, or out of range) for over 25 min while sets are logged on the Watch → no timeout
   prompt while the Watch is used. On return all the sets arrive, once and in order, and the Watch doesn't jump back.
5. The Watch app killed after a log, before the phone finishes → it comes back following, the log reaches the phone
   once, and the finish saves one Health workout.
6. The phone app force-quit before the first set, then reopened → same session id after the restore, and the next
   Watch set lands in it.
7. An exercise swapped on the phone → the Watch shows the new name, and a Watch log lands on the new exercise.
8. Another routine day opened in the same session → the display follows, and it is one Health workout.
9. The Action button pressed, and Hoje opened, while following → the followed workout comes forward; no second one.
10. Encerrar on the Watch → only the Watch stops (summary, Salvar). The phone goes on alone. Acompanhar brings it
    back.
11. The login expiring on the phone with Watch sets waiting → the Watch stops following and keeps them, and
    `Desligar relógio` counts them. After sign-in they reach Revisar, once.
12. Finish on the phone with Salvar → one Health workout with heart rate; Não salvar → none.
13. The phone force-quit for good → the prompt at 20 min; untouched, saved at 60 min, ending at the last contact.
14. A workout started on the Watch first, then Começar treino → the Watch keeps its own, and the phone stops sending.

## Files
- **Watch:**
  - `FreyaWatchCore/` `Follow.swift` (new), plus changes to `Link.swift` (`live` fields), `Session.swift` (Recovery,
    `StartRequest`, rest variant), `Home.swift` (Acompanhar), `Protocol.swift` (context keys, the not-full wipe
    keeps commands) and `Queue.swift` (the unsent count);
  - `FreyaWatch/` `AppModel.swift`, `Connectivity.swift` (`didReceiveMessage` with a reply, three-key context,
    `freya_cmd`/`freya_end` userInfo), `FreyaWatchApp.swift` (`handle`, `RootView`), `Workout.swift`
    (`startActivity` first, `beginCollection(withStart:)` later), `HomeView.swift`, `SessionView.swift` (action
    routing, no log button without a set key, the waiting screen) and `Localizable.xcstrings`.
- **Phone:**
  - `lib/lamaral/watch/link.dart`, `gym_link.dart` and `channel.dart` (the led marker);
  - `tool/lamaral/swift/watch/freya_watch_plugin.swift` (`locationType`);
  - `tool/lamaral/patches/80_watch.py`, if the "after Começar treino" and "after the restore" signals need a hook in
    gym mode (gym state already has `workoutStart`; the restore signal may need one line);
  - `test/lamaral/watch/fixtures/link_*.json` and the watch tests.
- **Docs and tooling:** `PROTOCOL.md` and `tool/lamaral/test.sh` (`MIN_PASSED`).
- **Shared with `claude/sleepy-wright-aix9ch`:** `tool/lamaral/test.sh` (the one `MIN_PASSED` line). That branch
  changes `lib/lamaral/gym_ui/**`, `tool/lamaral/patches/90_gym_ui.py` and `tool/lamaral/checks/gym_ui.sh`; this plan
  touches none of them. If the Começar treino signal can't come from gym state and needs the start page
  (`gym_ui/freya_begin.dart`, which that branch also changes), I'll stop and name it before touching it.

## Decisions, after the review
1. **`workoutStart` in `live`:** yes, set by Começar treino (point 7).
2. **The 5 s window:** dropped. The led marker, HealthKit at once, `beginCollection` when the `live` arrives, and
   "Treinar só no relógio" only by a tap (point 11).
3. **Encerrar on the Watch:** stops only the Watch. Open for Mateus.
4. **Old-id commands to Revisar:** yes, as the fallback after the restore-first lookup (point 5).
5. **Splitting the Health workout:** only on a new session id, not on a new day. The old one is discarded if no set
   was logged in it.
6. **The led marker in `locationType`** (new): `.unknown` for a led start, `.indoor` for the tile. The Watch builds
   its own workout configuration, so the marker never reaches Health. The alternative, a context key written first,
   can arrive after `handle()`.
7. **`select` by message only** (new): it carries no seq, so a dropped swipe leaves no gap.

## Review points and where they are
| Review point | Section |
|---|---|
| 1 Resend uncovered commands | How the Watch follows → Resending |
| 2 Waiting sets outlive end, Encerrar, an expired login; only a full wipe deletes; unsent report | Waiting commands are kept…; Wipe |
| 3 Action button, Hoje, a repeated start see following | Entering → Already following |
| 4 `live` send time | `live` carries → `sentAt`; The phone's `live`s |
| 5 Saved id after the restore | When the phone leads; Phone changes 3 |
| 6 Exercise name; no log button without a set key | `live` carries → `exercise`; Showing it |
| 7 Lead only after Começar treino | When the phone leads; Phone changes 2 |
| 8 `end` waits for recovery, `ending` until saved | End |
| 9 Split only on a new id | The phone's `live`s → New session id |
| 10 Use or any `live` restarts the timers | Timeouts |
| 11 No 5 s wait; led marker; "Treinar só no relógio" | Entering |
| Smaller: `status` on Acompanhar, bring back a left workout, no queued swipes | Entering → Hoje; Actions → Swipe |
| Device test additions | Device test steps 1, 4, 5, 7–11 |
