# Step 4: the Watch follows the iPhone (plan, revision 4: Mateus's decisions on the live link; the switch on since Dec 31)

Base: lamaral `a1d0f2ef`, branch `freya-link/step4-follow`. The switch (`freyaTogetherProvider`) stayed **off** through
step 4; the switch PR turned it on (below). Design source: health `runbooks/freya-phone-watch-interaction-REVIEW.md` §4.1–§4.3, and PROTOCOL §8
as built in steps 2–3c.

**Switch PR (Dec 31):** the switch is **on**. Mateus chose the internal TestFlight build for the device test, at the
gym on Jan 4 (the device list below was written for a local build). Workouts started on the Watch stay as they are;
the iPhone following them is step 5. The review of the switch PR shortened "Treinar só no relógio" to "Só no relógio"
(it filled the 42 mm Watch's button edge to edge); the followed summary says "Salvando no Saúde…".

Revision 2 took in the review of revision 1 (`383d1ace`). Revision 3 takes in the nine edits from the review of
revision 2 (`add149dc`), the seq-less swipe, the owner on each command and three more device checks. The tables at the
end map each review point to where it landed.

Revision 4 takes in Mateus's decisions on how the link behaves (after PR #28, `f5819374`): Encerrar on either device
ends the workout on both, and while connected both show the same exercise, set, reps and weight. The code follows in
one go after PR #28's review. The section "Revision 4" at the end has the details; the sections above it are updated
where they changed.

## Goal
When gym mode runs on the iPhone, the Watch shows the phone's current exercise, set, reps, weight and rest, and the
phone shows the Watch's changes: while connected both are always on the same set with the same values. It taps at
rest start, at rest end and on every log. It can log, adjust, skip a rest, add 30 s, pick a set and end the workout. Each of those goes to the phone as
a command, and the phone stays the only writer. The Watch's HealthKit session gives the one Health workout, with heart
rate and the phone's start time.

## Limits
- With the switch off (as through step 4), nothing changes for users: the phone never sends a `live` and never marks a
  start as led, so the Watch never follows. Since the switch PR it is on; turned back off, the same holds.
- Follow mode never writes an importer event (`session_open`, `log`, …) and never adds to `EventQueue`. A followed set
  exists only as a command.
- Watch alone and Phone alone stay as they are today.
- No mirroring (rank 16), no hiding of the phone's forwarded rest notification before T1 passes, no phone chip UI
  (it belongs to the switch PR: built there as the watch icon in gym mode's top bar, PROTOCOL.md "Replies").

## When the phone leads
The phone leads once gym mode is **past its start page or has a set done** (`freyaLinkLeads`, read from gym state
only). That covers Começar treino, a Dashboard or Continuar entry that lands on a set, the restore and a swipe.
- On the start page with nothing done it opens no link, sends no `live` and doesn't start the Watch.
- A phone that stays 5 min on the start page leaves the Watch untouched.
- Once it leads, it keeps leading for that workout: swiping back to the start page doesn't stop the link.
- `workoutStart` is gym state's: Começar treino's time, or the restored one.

After a phone restart the restore moves gym mode to the saved page in one step, together with the saved
`workoutStart`. Since a freshly opened gym mode sits on its start page with nothing done until then, the link opens
only **after the restore has run**. It then looks up the saved session id (`freya_link_session`) under the restored
`workoutStart`. The same workout so keeps its id across a restart. A new id should then only happen when the saved id
is truly gone. For that case, see "New session id" below.

## Phone → Watch: what `live` carries (protocol additions)
No app reads v2 `live` yet, so fields can still be added, as `unsent` was:
- **`workoutStart`** (int ms): gym state's start. The Watch's Health workout starts there.
- **`sentAt`** (int ms, phone clock): when this `live` was built. Per session, the Watch keeps the newest `sentAt`
  it accepted and ignores any `live` that isn't newer. A late message, an old context copy, or a resend that crossed a
  newer one can no longer move it back. `lastSeq` still has to cover the Watch's sent commands (below).
  - **A `live`'s age is judged by `sentAt`, never by when it arrived:** a context copy delivered late is as old as it
    was built. Acompanhar uses a `live` at most **20 min** old; a led start uses one at most **2 min** old.
- **`exercise`** (string ≤ 120 or null): the name of the current set's exercise, as gym mode shows it. A swapped
  exercise shows its new name.

**Watch → phone: what `cmd` carries (protocol changes).**
- **`owner`** (same form as `live.owner`): the account of the copy the Watch followed. The phone applies a command
  only to a session of that owner, and holds a late `log` for Revisar only under that owner. One account's sets so
  never reach another account's Revisar, even after a sign-out and a sign-in on the phone.
- **`seq` is null for `select`**, and required (1…1000000) for every other op. A swipe goes by message only and is
  never sequenced (below). Today both parsers and the phone's sequencer require a seq on every command; the change:
  - the Swift encoder writes `"seq": null` for `select`;
  - the Dart parser requires `seq` null for `select` and an integer for the rest, like the per-op fields;
  - the phone's handler applies a `select` of its open session and owner at once, outside the sequencer: it never
    moves `lastSeq`, is never kept ahead, never held, never written to `link_done`.
- The Swift parser keeps requiring a seq on the Watch-led ops it receives.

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
    3. Until then the screen shows "Aguardando o iPhone…". After 30 s with no `live`, it offers **"Só no relógio"**,
       which never starts by itself.
    4. Tapping that turns the running HealthKit session into today's Watch-alone workout. "Voltar" ends the session
       without saving.
    5. **The wait has a limit:** after **3 min** with no usable `live` and no tap, the Watch ends the HealthKit session
       without saving and goes back to Hoje. Nothing was recorded.
  - **A workout ending** (`ending`, the save not done yet): a led start **waits its turn**. It is kept as a pending
    start and runs once the save finished; it never saves the ending workout a second time.
  - **Not led** (the start tile, an older phone build): today's `startToday()`.
- **Hoje** shows **"Treino no iPhone · Acompanhar"** instead of `Iniciar treino` when the context holds a usable `live`
  at most 20 min old by its `sentAt`, and nothing runs on the Watch.
  - Tapping it sends `status` first (when reachable), so it follows a fresh `live`, not the context's.
  - (Revision 4: Encerrar now ends the workout on both, so there is no "left" session to bring back.)
- **Already following:** the Action button, Hoje and a repeated `startWatchApp` (led or not) all bring the followed
  workout forward. None of them starts a second one. `StartRequest.decide` gets the follow state next to the
  `SessionState`.

**State.** `FollowState` is a new Core type, host-tested. It is saved as `follow.json` (`untilFirstUnlock`) and
written before every send. It holds:
- owner, sessionId, routineId, dayId and workoutStart;
- the last accepted `live` and its `sentAt`;
- `highestSent`, and the commands no `live` has covered yet;
- the known rest `endsAt`s, the last contact (any `live` of the session) and the last use (any tap on a follow
  screen);
- the ids ended (by the phone or by Encerrar), and per session id the end of the part already saved to Health (`savedUntil`);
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
- **Encerrar** on the Watch while following **ends the whole workout, on both** (Mateus, revision 4; it replaces
  "stops only the Watch"). `Follow.encerrar` returns the new plan (stop the Watch, tell the phone, keep the commands).
  "Encerrar agora?" is asked only while sets are left. The end is a sequenced `cmd end` after every waiting set; see
  "Revision 4 → Encerrar ends both" for the rules.
- **Adjusting values** (Ajustar, the Crown): stays on the Watch in part 1; part 2 sends it as `cmd draft` (see
  "Revision 4 → Same set, same values").
- **Following again after a saved part.** After Encerrar and Salvar, or after a non-full wipe saved the workout (an
  expired login, then a new login), following the same session id again starts the new Health workout at
  `savedUntil` (where the saved part ended), not at `workoutStart`. The two Health workouts never overlap.
- **Sending:** every command except `select` goes by `sendMessage` with a reply **and** by
  `transferUserInfo(["freya_cmd": json])`. The phone already drops a repeat by `seq`.

**Resending.** The Watch resends every command a `live` hasn't covered yet:
- by `sendMessage`, whenever a `live` of that session arrives with `lastSeq` below it, and when reachability returns;
- by a new `transferUserInfo`, after 24 h, for one no longer in `outstandingUserInfoTransfers`, as `resendDue` does
  for events.

**Waiting commands are kept until the phone covers them.**
- They outlive an `end`, Encerrar, a session switch, a restart and an expired login. The expired login also sends a
  wipe that is not full: that wipe stops following but keeps them.
- **Only a full wipe deletes them** (`scope: all`, the confirmed logout). A full wipe from `Desligar relógio` carries
  `unsent`, the count the phone showed: when the Watch holds more (queued events plus waiting commands) than were
  shown, it keeps all of them, as it already does for events.
- They count in the unsent report: `QueueReport.count` and `live`/`idle` `unsent` add them to the queued events. So
  `Desligar relógio` and the logout warning show them.
- **A closed session's waiting commands** (ended on either device, switched away from, stopped by a wipe): no `live`
  will ever cover them. Each one is cleared when the phone's **ack** (`freya_ack`, PROTOCOL §8) names its seq: the
  phone sends it once its drain has handled the command (applied, Revisar for a `log`, or already had). A finished
  transfer (`didFinish userInfoTransfer`) is not enough: WatchConnectivity counts it even when the phone failed to
  store it (switch review M5). A delivered one no ack named goes again every 24 h (the phone drops a repeat by
  `seq` and acks it) and is given up 7 days after it was first queued, so it can't sit in the unsent count for
  good and block `Desligar relógio`.
- Commands of a session the phone has already closed land in Revisar on the phone (step 3a), under the command's
  `owner` only.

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
  - The Watch ends the current Health workout at its end time (below). It **saves** it if a set was logged in it (on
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
- **The end time the Watch picks itself** (timeouts, a new id, a wipe) is the later of the last contact and the last
  use of the Watch. An `end` from the phone carries its own `endedAt`.
- An `end` for the followed id may come by message, context or userInfo; the first copy counts. It moves the phase to
  **`ending(save, endedAt)`**, saved to `follow.json` before anything else.
- **No second save:** while the phase is `ending`, a further `end`, a timeout or a wipe changes nothing, and the
  save runs once at a time (an in-memory guard plus the phase). A led start meanwhile waits its turn (Entering).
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
- At 20 min with no contact: if the phone is reachable, the Watch sends `status`. Nothing is asked on the Watch, with
  or without an answer (Mateus, Dec 31: ending on one device ends the other, no question): it keeps the workout until
  the phone's `end` arrives.
- At 60 min, it moves to `ending(save: true, endedAt: the later of last contact and last use)`.

**Restart and recovery.**
- `Recovery.decide` gets the follow state. A recovered HealthKit session with `follow.json` → resume in its phase
  (`following`, `dropped`, or carry out `ending`). Today it would be `endOrphan`.
- Without a recovered session, it waits the grace period, then restarts the session starting at `workoutStart`, as
  Watch alone does.

**Wipe or another owner.**
- **A wipe that is not full** (expired login, not opted in): following stops and the Health workout is saved, ending
  at the later of last contact and last use, if a set was logged, else discarded. The waiting commands stay.
- **A full wipe:** the workout is discarded and the waiting commands are deleted, with their transfers cancelled.
- A `live` of another owner is ignored. Without a copy there is no owner to match, so nothing is followed.

**Context.** The phone's context has up to three keys: `freya` (copy or wipe), `freya_live` and `freya_end`. Today
the Watch drops any context with more than one key. It will parse each key on its own, so a bad `live` never costs
the copy.

## Phone changes in this step (switch still off)
1. **`live` fields:** `workoutStart`, `sentAt` and `exercise`, in `link.dart`, the fixtures, `PROTOCOL.md` and the
   Swift parser.
2. **`cmd` changes:** `owner` on every command; `seq` null for `select` (parser, sequencer bypass). A command of
   another owner is never applied, and a late one is held only under its own `owner`.
3. **The phone leads past the start page or with a set done** (`freyaLinkLeads`). No link, `live` or `startWatchApp`
   before that. `startWatchApp` sends the led marker (`locationType = .unknown`).
4. **Opening after a restart:** follows from 3. The link opens only after gym mode's restore has run, then looks up
   the saved id under the restored `workoutStart`.
5. **Leftover a:** `_onGym` updates the plan before it registers the rows. Today a row for a set that isn't in the old
   plan is skipped, and since `phoneRows` was already updated, it is never tried again.
6. **Leftover b:**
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
| The `end` is lost | 20 min: `status` when reachable, nothing asked on the Watch; 60 min: saved, ending at the later of last contact and last use |
| A second `end`, timeout or wipe while the save runs | Nothing: one save at a time |
| A led start while a workout is ending | Waits, then runs after the save |
| The phone never sends a `live` after a led start | "Aguardando o iPhone": "Só no relógio" from 30 s; at 3 min the session ends unsaved |
| A saved part (non-full wipe), then Acompanhar after a new login | The new Health workout starts where the saved part ended; no overlap |
| Encerrar on the Watch with the phone away | The Watch ends and saves Health now; the phone applies the waiting sets, then the end, on return |
| A late Watch end after the phone went on (a later phone set) | The phone ends it too, without a question, at that later set |
| A late Watch end after the phone started a new workout | Dropped: another session id never ends |
| A Watch end while gym mode isn't open | Kept on disk until that workout reopens |
| Both edit reps or weight at once (part 2) | The phone decides by `draftRev`; a Watch edit on an old base is dropped and corrected |
| A closed session's waiting commands | Cleared as each queued transfer finishes; the unsent count drops to 0 |
| `Desligar relógio` with more waiting than it showed | The wipe keeps them all |
| A command of another account (sign-out, then a new sign-in) | Never applied, held only under its own account |
| The phone sits 5 min on the start page | Nothing reaches the Watch |
| Gym mode entered from the Dashboard, Continuar, a restore or a swipe | The link opens once past the start page or with a set done |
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
  - the led marker → `waiting`, a not-led start → `startToday`; "Só no relógio" only by a tap; the 3 min
    limit; a led start while `ending` waits, then runs;
  - a `live`'s age by `sentAt` (20 min for Acompanhar, 2 min for a led start), never by arrival;
  - `StartRequest` while following (Action button, Hoje, a repeated start);
  - Acompanhar: `status` first, and it clears a "left" mark;
  - `live` acceptance by `sentAt` and `lastSeq`, and the timer refresh from a `live` that wasn't accepted;
  - the seq rule (outstanding transfers, lost state) and the resend rule;
  - `select` never queued while unreachable;
  - commands kept through `end`, Encerrar, a not-full wipe and a restart; deleted only by a full wipe; a
    `Desligar relógio` wipe that showed fewer keeps them; counted in `QueueReport`/`unsent`; a closed session's
    cleared as its transfer finishes (also one that finished before the close);
  - `owner` on every command; `select` with a null seq;
  - the end time (later of last contact and last use); `savedUntil` as the next start after Encerrar + Salvar and after
    a non-full wipe; `Follow.encerrar`'s plan;
  - a new id splits the Health workout (save vs discard by sets), a new day doesn't;
  - the display: from the copy, without that day, `exercise`, no `setKey` → no log button;
  - local rest while dropped; known rests and the 2 s rule;
  - `ending`: waits for recovery, retried after a failed save, cleared only on success, never a second save;
  - the 20/60 min timers and what restarts them; `status` with no answer → nothing asked; recovery with `follow.json`;
    the three-key context;
  - "no `EventQueue` entry in follow mode", checked after every action.
- **Dart:**
  - the three new `live` fields and the `cmd` changes (`owner`, seq-less `select`) in `link.dart` and the fixtures
    (both parsers read the same golden files);
  - the handler: another owner's command not applied, a late one held only under its owner, `select` applied outside
    the sequence;
  - `freyaLinkLeads`: no link on the start page with nothing done; the link once past it or with a set done
    (Dashboard, Continuar, restore, swipe); the led marker on `startWatchApp`;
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
10. Encerrar on the Watch (revision 4) → with sets left it asks "Encerrar agora?"; with none left it doesn't. The
    phone's workout ends too, with the Watch's end time and every Watch set in it, and Health has one workout.
11. The login expiring on the phone with Watch sets waiting → the Watch stops following and keeps them, and
    `Desligar relógio` counts them. After sign-in they reach Revisar, once.
12. Finish on the phone with Salvar → one Health workout with heart rate; Não salvar → none.
13. The phone force-quit for good → nothing asked on the Watch at 20 min; saved at 60 min, ending at the later of the
    last contact and the last use.
14. A workout started on the Watch first, then Começar treino → the Watch keeps its own, and the phone stops sending.
15. A led start with no link (the phone's Wi-Fi and Bluetooth off right after the start, or gym mode closed at once) →
    "Aguardando o iPhone", then "Só no relógio" from 30 s; untouched, back to Hoje at 3 min with nothing in
    Health.
16. "Só no relógio" tapped → a Watch-alone workout; its sets reach the phone through the importer, once.
17. A non-full wipe saved the workout (expired login), then a new login and Acompanhar, then the phone finishes with
    Salvar → the Health app shows two workouts that don't overlap: the second starts where the first ended. (Was:
    Encerrar and Salvar, then Acompanhar; Encerrar now ends both, so the session can't be followed again.)
18. Encerrar on the Watch with the phone out of reach (Bluetooth and Wi-Fi off) after two Watch sets → the Watch
    ends and saves Health at once. On return the phone gets both sets, then the end, in that order; one Health
    workout.
19. The same, but a set logged on the phone while apart, after the Watch's Encerrar → on return the phone ends the
    workout too, without a question, at that set, which stays in it; nothing is saved to Health twice.
20. Encerrar on the Watch, then Começar treino on the phone right away, and the end arrives late → the new workout is
    not ended.
21. (Part 2) Reps and weight changed on the phone → the Watch shows them within a second; changed on the Watch →
    the phone shows them. Both changed at once → both end up with the phone's.
22. (Part 2) Watch out of reach, reps changed on it, then the set logged on the phone → the Watch's change is never
    applied; the Watch shows the phone's logged values when it reconnects.
23. Health permission off, then Encerrar and Salvar → "Sem permissão do Saúde: o treino não foi salvo no Saúde", and
    the next workout starts normally. With permission on but the save failing → "O Saúde não salvou o treino" with
    Tentar de novo / Não salvar; nothing is discarded until a tap.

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
  - `lib/lamaral/watch/commands.dart` (owner checks, `select` outside the sequence);
  - no gym mode hook: `freyaLinkLeads` reads `currentPage` and the progress, and the restore sets both in one step;
  - `test/lamaral/watch/fixtures/link_*.json` and the watch tests.
- **Docs and tooling:** `PROTOCOL.md` and `tool/lamaral/test.sh` (`MIN_PASSED`).
- **Shared with `claude/sleepy-wright-aix9ch`:** `tool/lamaral/test.sh` (the one `MIN_PASSED` line). That branch
  changes `lib/lamaral/gym_ui/**`, `tool/lamaral/patches/90_gym_ui.py` and `tool/lamaral/checks/gym_ui.sh`; this plan
  touches none of them. "Leads" comes from gym state, so `gym_ui/freya_begin.dart` is not needed.

## Decisions, after the review
1. **`workoutStart` in `live`:** yes, gym state's start (Começar treino's time, or the restored one).
2. **The 5 s window:** dropped. The led marker, HealthKit at once, `beginCollection` when the `live` arrives, and
   "Só no relógio" only by a tap (point 11).
3. **Encerrar on the Watch:** ends the whole workout on both (Mateus, revision 4). Was "stops only the Watch".
4. **Old-id commands to Revisar:** yes, as the fallback after the restore-first lookup (point 5).
5. **Splitting the Health workout:** only on a new session id, not on a new day. The old one is discarded if no set
   was logged in it.
6. **The led marker in `locationType`** (new): `.unknown` for a led start, `.indoor` for the tile. The Watch builds
   its own workout configuration, so the marker never reaches Health. The alternative, a context key written first,
   can arrive after `handle()`.
7. **`select` by message only:** it carries no seq, so a dropped swipe leaves no gap (confirmed; parsers and
   sequencer changed for it).
8. **The waiting-screen limit is 3 min** and the led-start age limit 2 min (revision 3, points 2 and 6).
9. **The expired-login wipe is not full** (confirmed).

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
| 11 No 5 s wait; led marker; "Só no relógio" | Entering |
| Smaller: `status` on Acompanhar, bring back a left workout, no queued swipes | Entering → Hoje; Actions → Swipe |
| Device test additions | Device test steps 1, 4, 5, 7–11 |

## Revision 3: the review of `add149dc`
| Review edit | Section |
|---|---|
| 1 A closed session's waiting set cleared when its transfer finishes | Waiting commands are kept… |
| 2 A `live`'s age by `sentAt`: 20 min Acompanhar, ~2 min led start | `live` carries → `sentAt`; Entering → Hoje |
| 3 Health end = later of last contact and last use | End |
| 4 Following again starts where the saved part ended | Actions → Following again after a saved part |
| 5 No second save while ending; a led start waits | Entering; End |
| 6 A time limit for "Aguardando o iPhone" | Entering → led start, step 5 |
| 7 `status` with no answer at 20 min → no prompt since Dec 31 (the Watch keeps going until the `end` or 60 min) | Timeouts |
| 8 Lead once past the start page or with a set done | When the phone leads |
| 9 `owner` on each command; `Desligar relógio` keeps unshown sets | `cmd` carries; Waiting commands are kept… |
| Swipes without a seq: parsers and phone | `cmd` carries; Phone changes 2 |
| Device test additions | Device test steps 15–17 |

## Revision 4: Mateus's decisions on the live link
Mateus, after PR #28: "End the whole workout: one tap on the Watch finishes it on both", "the watch and app should be
always syncing and on the same exercise and on the same rep", "end in one, it syncs to the other".

| Decision | Where |
|---|---|
| 1 Encerrar on the Watch ends both | Actions → Encerrar; below → Encerrar ends both; Decisions 3; device 10, 18–20 |
| 2 An end on the iPhone ends the Watch | As built (`end`, `FollowData.end`); unchanged |
| 3 Same exercise, set, reps and weight | Goal; Actions → Adjusting values; below → Same set, same values (part 2); device 21–22 |
| 4 A Watch-started workout followed by the iPhone | Next step, its own PR; outlined below |
| 5 Out of reach: each keeps working, both catch up | As planned (Waiting commands, Resending); device 18–19, 22 |

### Encerrar ends both (part 1, PR #28)
- **Asking:** "Encerrar agora?" shows only while the followed day has sets left (a page not in `done`). With none
  left, Encerrar ends at once. Once shown it stays until it is answered: the phone's `live`s don't close it, and its
  set count follows them.
- **The command:** `cmd end` (now also a Together op, Watch → phone; fixture `link_cmd_end_watch.json`) with `seq`,
  `at` (the tap, whole ms) and `saveToHealth: null` (Health is the Watch's own). Its seq is the next one, so it comes
  after every waiting set and the phone's sequencer applies those first. It goes by message and by
  `transferUserInfo`, and waits in the outbox like any command.
- **On the Watch at once:** Health is saved once, ending at the tap, with no choice after it (switch PR, Mateus:
  "Encerrar on the Watch ends that workout, full stop"; it replaced the summary's Salvar no Saúde / Não salvar). Out of reach this is the same: the Watch ends
  now and the `end` waits. While it waits the Watch never follows that session again (no led start, Acompanhar or
  split can rejoin it). The phone's own `end` coming back saves nothing and only drops the waiting `end`.
- **A session followed again after its end:** `book.ended` keeps the end's time. Only a `live` built after it (by
  `sentAt`) is followed: the phone reopened that workout (leaving without saving and coming back can keep the id).
- **On the phone** (`WatchCommandHandler`, op `end`): applied only for the open link session and its owner, so it
  never ends a newer workout (Começar treino after the end gets a new id) or another account's.
  - No phone set after `at`: the phone closes its workout as its end page's Salvar does (`datetimeEnd` = `at`), and
    the usual `end` goes back.
  - A phone set **saved** after `at` (the user went on on the phone while apart): the phone ends it too, without a
    question (Dec 31), at that save, so the set stays inside the workout. The time a set was saved counts, and its
    row's date (when its form opened).
  - A late `end` (gym mode not open, the app restarted) is applied to the stored workout when it arrives, with the
    same check for later phone sets, and gym mode's restore doesn't bring that workout back. Only when the workout
    isn't stored yet is it kept on disk, out of Revisar, until that workout's handler opens; the logout wipe deletes
    it; 2 days are the last resort.
- **Watch code:** `FollowData.encerrar(now:outstanding:)` returns `FollowStop(stopWatch: true, tellPhone: true,
  keepCommands: true, endedAt: tap, json:)`. The "left" mark and its Acompanhar exception are gone.

### The review of `f5819374` (part 1, PR #28)
| Finding | Fix |
|---|---|
| 1 A failed Health save spoils the next workout | Watch alone: a failed save still clears the session (`finish` discards after a failure) |
| 2 Stuck on the summary | Second review: a failed save keeps the workout and asks ("O Saúde não salvou o treino": Tentar de novo / Não salvar); discarded alone only without Health permission, and said ("Sem permissão do Saúde"); nothing retries it by itself |
| 3 Health twice after a crash | `saveStarted` is on disk before HealthKit finishes. Second review: one route (`FollowData.endRoute`) for every end: never a save without a session once one had started; recovery counts as running from its first `recover()`, and an end waits for it |
| 4 Wrong end time after a crash | Contact is counted from the `live`'s `sentAt`, never its arrival |
| 5 A seq reused after following again | `book.highestSeq` per session (2 days); `nextSeq` is above it |
| 6 A reopened workout refused | A `live` built after the end is followed again |
| 7 A wipe while "Aguardando o iPhone" | Ends the led start's HealthKit session |
| 8 Phone: no `live` after reopening | `_detach` clears `_lastLiveContent` |
| The prompt stays after the phone answers | A fresh `live` closes it |
| A led start lost while the summary shows | It waits its turn, as while ending |
| A switch doesn't set `followSaving` | It does. Second review: a failed save of the old part is kept and asked like an end (`heldPart`); the new part's Health workout starts after the answer, and its end waits for it |
| (second review) A set's date is when its form opened | The phone compares the time a set was saved |
| (second review) A late end lost if gym mode never reopens | Applied to the stored workout when it arrives |
| (second review) A led start after the summary | Asks the phone for `status` (its `live`s may be too old) |
| (second review) An added exercise's sets don't count as left | "Encerrar agora?" also asks while the phone's set on screen isn't done |
| (third review) A relaunch while a switch's old part is held starts a new session | No new session while a part is held; Tentar de novo saves from the part's own start, Não salvar touches no new part |
| (third review) A second switch while a part is held or saved | It waits (`partSaving`, `heldPart`); a later `live` brings it again. A relaunch mid-save: the session back → held and asked; gone → never saved again |
| (third review) No session at the switch: the old start fell back to its end | The switch carries the old part's `healthStart` |

### Same set, same values (part 2: built in its own PR after #28; the wire in PROTOCOL.md §8)
As built: the unit travels as the copy's `weightUnitId` (`Values.weightUnit`), which covers kg, lb and the other
wger units (plates); a watch edit's base is one `base` object in `cmd`.
What doesn't hold today, as the review found:
- `live.draft` sends the plan's numbers (`Log.fromSetConfigData`), not the phone form's: with "keep last values" on
  they differ before any edit. RIR changes on the form don't notify. No unit (kg/lb) travels with the numbers.
- The Watch prefers its own last set over the numbers sent; sets logged on the phone arrive as keys only (the Watch
  shows the plan's numbers for them).
- An exercise added mid-workout has no set key. A set missing from the Watch's copy leaves the Watch on the old set,
  and Registrar does nothing there.
- A set undone on the phone stays done on the Watch.
- A swipe out of reach is never corrected.
- A Watch not reached at the start stops the phone's sending, including the context `live` Acompanhar needs.

What part 2 does:
- **The phone's numbers:** `live.draft` = `gymLogProvider`'s values with their set key, once the form has loaded its
  last values; RIR changes notify; the unit goes with them. `done` carries each logged set's values, and a set
  undone on the phone leaves `done` (the Watch drops it).
- **Who wins: the phone, by a counter per set.** The phone keeps a `draftRev` for each set, raised **only by the
  phone's own changes** to that set's values. `live` carries the shown set's `draftRev` and `draftEpoch` (a random id
  made when the phone's link opens; a phone restart makes a new one, since the counters live in memory).
- **A Watch edit:** `cmd draft` with `setKey`, `values`, the `draftEpoch`/`draftRev` it was based on and `edit` (the
  Watch's own counter for that set, raised on every edit). No seq, by message only, never queued or saved as a set;
  only for the set on screen and not yet done. The phone applies it when epoch and rev still match (the phone made no
  change since) and the `edit` is newer than the last it applied; else it drops it. Watch edits don't raise
  `draftRev`, so fast Crown turns based on the same rev all apply, in `edit` order; none is dropped.
- **`live` says which Watch edit it includes:** `watchEdit`, the last `edit` the phone applied for that set. The
  Watch keeps showing its own value while `watchEdit` is below its newest edit and the rev hasn't moved; a `live` that
  moved the rev (a phone change) or the epoch (a phone restart) wins, and the Watch drops its unapplied edits.
- **No reply to an edit** (the message failed, or no `live` came back): the Watch keeps its value and marks nothing;
  when the phone is reachable again it sends `status`. If the answer's epoch and rev still match its base, the Watch
  sends its newest edit again, once; otherwise the phone's values win. An edit is never queued for later.
- **No flicker:** while the Crown turns, the Watch sends at most a few edits a second (the last one always). "Ajustar"
  updates while open.
- **`done` with values stays under 16 KiB:** `done` stays the keys (≤ 500); a separate `doneValues` carries values for
  at most the 100 most recent sets (each ≤ ~70 bytes, so ≤ ~7 KiB). The encoder checks the whole `live` against
  16 KiB and drops the oldest values first, never keys; both parsers keep the cap.
- **Sets the copy lacks, added exercises:** the Watch shows the phone's set from `live` alone (`setKey`, `exercise`,
  values) and can log it. An exercise added on the phone gets keys of their own form, `x<id>:<n>` with `id` unique in
  the session (never a server slot entry id), so they never match a set of the copy; keys go by id, never by
  position, so adding one never shifts another set's key. Both parsers accept that form. The `x<id>` keys survive a
  phone restart (saved with gym mode's progress) and are part of the plan the phone logs by, which today needs a
  `slotEntryId` for every set: an added exercise's sets get their place in that plan without one.
- **Units:** `cmd log`, `cmd draft` and `doneValues` carry the weight's unit (kg or lb); the phone saves the set in
  that unit, never converts silently.
- **After a Watch restart** its edit counter for a set continues from `live.watchEdit`, so a new edit is never taken
  for an old one.
- **The Watch's own last set** is used only when the phone sent no numbers for that set; the phone's numbers win.
- **Before the switch goes on** (also part 2): a late `end` first adds the Watch's late sets still waiting in Revisar
  (`gym_link.dart`, the stored-end path), so none is left out of the ended workout; the save time of sets in
  exercises added on the phone is recorded too (the ledger stamp, `gym_link.dart` near the added-exercise write);
  the Watch taps the wrist when the Health question ("O Saúde não salvou o treino") appears.
- **Swipes:** a failed swipe, or reachability coming back, sends `status`; the phone's `live` puts the Watch on its
  set.
- **Not reached at the start:** the phone keeps the context `live` current (Acompanhar needs it) and keeps answering
  `status`, without resending by message.
- **Tests:** each point above, both sides, plus device steps 21–22 (revised by this list).

### Step 5, outline only (its own PR, after the iPhone-led version)
Superseded by its plan, `STEP5-PLAN.md` (revision 3 with the technical manager's changes, PR #36 on
`freya-link/step5-plan`), which the code's "STEP5-PLAN.md §…" comments cite; built in three PRs: A (the watch keeps
commands until the iPhone confirms), B (the watch side), C (the phone side). The outline below is kept as it was.
A workout started on the Watch is followed by the iPhone, the mirror of this step:
- The Watch leads: it sends its `live` (it already answers with one, `ownLive`) on every change, and the phone shows
  it in gym mode as a follower, with "Treino no relógio".
- The phone acts through the Watch-led ops already in the protocol (`log`, `skipRest`, `addRest`, `pause`, `end`, plus
  `draft`); the Watch stays the writer through its importer events, so a set still reaches the server once.
- Ending on either ends both, as here; out of reach each keeps working and catches up.
- It needs its own plan revision: how the phone's follower screen fits the Freya UI, how Watch-led sets and the
  importer meet the phone's own rows, and the device tests.
