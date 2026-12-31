# Step 5: the iPhone follows a workout started on the Watch (plan, revision 3: approved with changes, Dec 31)

Base: `freya-link/switch-on` at `ab10e081` (the switch PR, #35; lamaral `ddf29621`). Design source: health
`runbooks/freya-phone-watch-interaction-REVIEW.md` §4.7 ("Watch-led", revised 2026-12-29), mapped onto today's code
and updated with Mateus's later decisions. **No code before this plan has passed an independent review.**

Revision 2 settles the reviewer's ten points on revision 1 (one writer; one workout id; the same set from both sides;
both started one; ending once; change of leader; when the iPhone notices; a different routine on each side; numbered
commands phone → Watch; older apps, pictures, tests, device steps), and takes in Mateus's Dec 31 answer on Encerrar.

Revision 3 takes in the approval's changes (technical manager, Dec 31): two out-of-reach workouts on the server (§2.4),
the follower's buttons gated on `freya_led` (§2.10, §4), the target is Monday's build (§7), the phone's end time clamped
on the Watch (§3), unsent numbers said when the Watch ends or refuses (§4), the Dashboard banner and "the empty side gives
way" moved to the next build (§6), and the work split into three PRs (§7). The three questions of revision 2 are
answered as the plan proposed (§8). From the code review of the switch PR (#35, `ab10e081`), four more points:
- **A workout started on the Watch saves at once too:** its summary still asks Salvar no Saúde / Não salvar
  (`summaryAsks`, `finish`). Encerrar ends the workout, on either device, with no question after it: Health is saved
  at once, ending at the tap; the summary shows "Salvando no Saúde…" until it is saved (PR B, §3).
- **`watchBusy` is no dead end:** today the iPhone stops asking until the Watch's workout ends. Following needs it to go
  on asking (`status` as in §2.7), so the struck-through sign means only "two workouts" (both started, §2.4) or "an
  older Watch app" (§2.10) (PR C).
- **Ask the Watch before publishing the id:** `_open` publishes the workout id (`freyaLinkChosen`) before it asks the
  Watch. With step 5 the Watch's answer can make it a follower of the Watch's workout instead, so it asks first, then
  publishes (PR C).
- **`freya_follow` stays exactly `"1"`;** a new ability gets a new key (`freya_led`), never a new value.

Mateus's decisions that apply:
- 2026-12-29: "the device I start leads the exercise … if I have only one of the devices with me, I can go end to end
  with it". Start on the Watch → the Watch leads and the iPhone follows (Watch-led).
- 2026-12-31: ending on one device ends the other, with no question. The confirmation on the device where the end is
  tapped stays, and so does the message when Health fails to save.
- 2026-12-31: "one workout, the devices are just two ways into it. So Encerrar on the Watch ends that workout, full
  stop." The switch PR applies this to Together (Encerrar saves to Health at once, no choice after it); step 5 applies it
  to Watch-led from both sides.
- 2026-12-31: the live link ships in the internal TestFlight build for the gym test on Monday, Jan 4. Step 5 ships in
  that build only if it is solid in time; otherwise the build goes out with the switch PR alone (start on the iPhone).

## 1. Goal
A workout started on the Watch is shown live on the iPhone: the same exercise, set, numbers, rest countdown and
progress. From the iPhone one can log the Watch's current set, skip a rest, add 30 s, pause or resume, and end the
workout. It is one workout seen through two devices.

## 2. The ten points, settled

### 2.1 One writer
**The Watch is the only writer** of a Watch-led workout. Every set, from either device, becomes a Watch event
(`session_open`, `log_upsert`, `session_close`) that reaches the server through today's queue and importer. The phone
never writes a row, a session, a stored rest or a Health workout for it: no `ensureSession`, no `WatchCommandHandler`,
no gym-mode save. A phone tap is a `cmd` to the Watch, which applies it with its own Registrar path. One road per
workout, so the importer's W-F3 rule (an existing session only changes its end and impression) never meets a second
writer.

### 2.2 One workout id
The id is **the Watch's session id**, from its `session_open`, which the importer already uses as the workout
session's id (`import.dart` `_writeSession`). The follower takes it from the Watch's `live.sessionId` and never calls
`_idFor`, `freya_link_session` or the "session the app would join" lookup. A late import changes nothing: when the
`session_open` arrives (seconds or hours later) it inserts the row under that same id, and every `log_upsert` carries it.
The follower never shows a phone-side row id, so there is nothing to reconcile.

### 2.3 The same set from both sides
The Watch's `live` is the single source of what is on screen: `setKey` (the page, `nil` outside `active`), `draft` (the
numbers the set page shows, `SessionEngine.draft`), `exercise` (name from the copy), `done` and `doneValues`, `rest
{endsAt, total}`, `paused`, `phase`, `canLog`, `lastSeq`. The phone renders only the last `live`; it never moves on by
itself. A phone `log` names the `setKey` and carries the phone's `values`; the Watch applies it only to that page if it
is still current and not logged (§3.3). If the Watch logged it meanwhile, the phone's `log` is refused and the next
`live` shows where the Watch is. Numbers edited on the phone stay on the phone until Registrar (plan; Question 1); the
Watch's own Ajustar edits change `draft` and the phone shows them unless the phone field is being edited.

### 2.4 Both started one
Possible starts, and what happens:
| Case | Behaviour |
|---|---|
| Watch started, then gym mode opened on the phone | Status-first open (§4.1) finds the Watch's workout → follower. No phone workout. |
| Phone started (Together, switch PR), then the Watch | The Watch is led (`led` start) or offers Acompanhar; it never starts its own. Unchanged. |
| Both started seconds apart, in reach | The phone's Começar treino sends `status` first (§4.1). If the Watch already runs its own workout, the phone follows it and does not start one. If the phone's start reached the Watch first, the Watch follows (Together). The first start to reach the other device wins; the second becomes a follower. |
| Both started out of reach (Watch alone + Phone alone, one routine) | Neither knows; **neither device ends the other's workout**. Each records its own sets; only the Watch writes Health, so there is **one Health workout**. On the server, the phone's sets join the Watch's session when the Watch's `session_open` was imported before the phone's set was written: `freyaOpenWorkoutSession` / `_sessionIdFor` pick the open session of the routine (lookup kept as it is). Then it is **one session with both devices' sets**, and its end is the later of the two ends (the importer's update and the end page both write `datetimeEnd`; the later write must not be an earlier time, to be checked by the test and fixed if it isn't). If the phone wrote a set first, it created its own session, and the Watch's import later inserts a second one under the Watch's id (the importer never joins a session, W-F3): **two sessions**, each with its own sets, none lost. When the two meet in reach, the phone's top bar shows the struck-through watch (Treino em andamento no relógio). |
| Phone started while the Watch's own workout is out of reach | The same as the row above: the phone doesn't know the Watch runs one, so it starts its own. Its sets join the Watch's session only if that session was already imported. Back in reach, `status` finds the Watch's workout, and the phone keeps its own workout (no switch to following mid-workout); the sign shows both run. |
| The Watch's workout is from an older Watch app | See §2.10. |

### 2.5 Ending on either ends both, once
- **On the Watch (Encerrar):** as today for Watch alone: `session_close` with the tap's time, Health saved at once
  ending at the tap (Mateus, Dec 31: no Salvar no Saúde / Não salvar after it, as the switch PR does in Together). The
  phone's follower gets `phase: ended` on its next `status` and closes with "Treino no relógio encerrado" / "Workout on
  the watch ended".
- **On the phone (Encerrar treino):** the confirmation on the phone ("Encerrar treino?" / "End workout?", Encerrar /
  Voltar). The phone sends `cmd end`; the Watch ends exactly as its own Encerrar (one `session_close`, end time = the
  phone's tap `at`, Health saved at once), without asking. No Salvar/Não salvar on either side.
- **Once:** the Watch applies the first `end` it meets; a second (its own tap crossing the phone's, or a resend) finds
  `phase: ended` and is answered only. `session_close` is enqueued once by `SessionEngine.end`; the importer's update
  only sets the end. One HealthKit session → one Health workout.
- **Out of reach:** the phone says "Relógio fora de alcance: encerre no relógio" / "Watch out of reach: end it on the
  watch" and ends nothing (the phone holds no workout to end).
- The message when Health fails to save stays on the Watch ("O Saúde não salvou o treino", Tentar de novo / Não salvar).

### 2.6 Change of leader
There is none in step 5: the Watch that started stays the leader until the end. "Treinar só no relógio" is a Together
button (the Watch gives up waiting for the phone) and does not apply here. A Watch relaunch or recovery restores its
session with `phoneSeq` (§3.2) and answers `status` as before; a phone restart finds it again by `status`. "Continuar
só no iPhone" (the Watch lost mid-workout) is left out (§6); with the Watch lost, the workout is finished on the Watch
when it is back, as Watch alone today (Watch alone has no automatic end; follow mode's 60 min save does not apply).

### 2.7 When the iPhone notices
- **Gym mode opened** (Começar treino, the Dashboard, Continuar): `status` first when the Watch is reachable (≤ 3 s, a
  spinner on the button). No wait when not paired, not installed or not reachable.
- **App closed or in the background:** the phone notices nothing and pushes nothing; the Watch pushes nothing unasked.
  The Watch's workout is found when gym mode is opened next (the Dashboard banner is the next build, §6).
- **Another page of the app while following:** polling stops; returning to the follower sends `status` at once.
- **Polling:** `status` every 3 s while the follower is visible and the app is in the foreground; none otherwise.

### 2.8 A different routine on each side
The follower never reads the phone's routine for what to show: name, set count, numbers and done sets come from the
Watch's `live`, so an older copy on the Watch, a swapped or an added exercise on the phone can't make the two screens
disagree. Consequences, said plainly:
- The Watch's copy decides the plan of a Watch-led workout. An exercise added or swapped on the phone after the copy was
  sent is not in it (as Watch alone today).
- "Atualizar carga" (the phone's progression suggestion) is not offered in the follower: it writes the routine, which
  the Watch-led workout doesn't read until the next copy.
- `exercise` missing from the `live` (a key the copy lacks) → the follower shows "Exercício do relógio" / "Watch
  exercise" and still allows logging by `setKey`.
- The import checks every log against the ledger's refs (`unknownRef` → Revisar), as today.

### 2.9 Numbered commands phone → Watch
- **Seq:** the phone numbers its commands per Watch session, from `live.lastSeq + 1`. One in flight at a time; a retry
  resends the same `seq` and payload.
- **Settling:** applied = any reply of the same session with `lastSeq ≥ seq`; not applied = the reply to that `cmd`
  with `lastSeq < seq`; gone = `idle`, `ended` or another session. No reply in 3 s: "Não enviado ao relógio" / "Not sent
  to the watch", what was typed kept, a retry button. Commands go by `sendMessage` only (never queued): a command that
  can't be delivered now is not applied later by surprise.
- **Limits:** `seq` 1–1 000 000; values in the ranges `cmd log` already enforces (`Link.swift`, `link.dart`); at most
  one command per 300 ms from the UI.
- **Account checks:** the Watch applies a `cmd` only when its `owner` equals the Watch's copy owner and `sessionId` is its
  running workout; anything else is answered with its `live` (or `idle`) and changes nothing. The phone follows only a
  `live` whose owner is the signed-in account.
- **Revisar:** a Watch-led workout needs no phone Revisar: every set is a Watch event and the import's own checks apply.
  The switch PR's M5 (a Watch command lost when the phone's inbox write fails) is about Together's Watch → phone
  commands; it is fixed in this step by a confirmation the phone sends for a closed session's commands (`cmd ack` with
  `upTo`), and the Watch keeps them until it arrives (24 h resend as today).

### 2.10 Older apps, pictures, tests, device steps
- **Older Watch app:** it answers `status` with `draft: nil`, `exercise: nil`, `lastSeq: 0` and ignores `cmd`. The
  Watch app reports `freya_follow` since the switch PR; step 5 adds `freya_led = "1"` in the same context for "applies
  phone commands". **The follower's buttons are gated on `freya_led`, never on `canLog`:** today's Watch sends `canLog:
  true` for its own workout without applying any command. Without `freya_led` the phone shows the Watch's workout
  read-only ("Treino no relógio · atualize o app do relógio" / "Workout on the watch · update the watch app"), no
  buttons.
- **Older phone app:** never sends `cmd` to the Watch's own workout; the Watch behaves as today.
- **Pictures** for Mateus before the build (early, before code review of PR C): the follower (set, rest, out of reach,
  ended, read-only, the last set not logged), the phone end question, PT and EN, small iPhone, 200 % text; the Watch unchanged.
- **Tests** in §5, **device steps** in §5.

## 3. Watch side
1. `live` of its own workout filled in fully (§2.3) and `canLog` = the page is the current one, not logged, `.active`,
   no hold running.
2. **`SessionState.phoneSeq: Int?`** (optional, so a session saved by an older build restores), the last phone command
   applied; `live.lastSeq` carries it. Persisted before the reply is built.
3. **Applying a `cmd`** in `receiveLink` (owner and session checked, §2.9):
   - `log`: only for `setKey == page.key`, page not logged, `.active`, no hold. Then `SessionEngine.log`, `record`, rest
     and taps, with the phone's `values`. Otherwise refused (the reply's `lastSeq` stays below).
   - `skipRest` / `addRest`: only when `rest` (whole ms) equals the current rest's `endsAt`.
   - `pause`: names the target; already in that state = applied as a no-op (moves `phoneSeq`).
   - The Watch's own Encerrar (Watch-led and Watch alone): Health saved at once, ending at the tap, no Salvar no Saúde
     / Não salvar; the summary shows "Salvando no Saúde…" until saved. A failed save still asks.
   - `end`: in `.active` or `.endPrompt`: the Watch's own end at the phone's `at` **clamped between the Watch's last
     logged set (or its start) and the Watch's own clock**, Health saved at once, no summary question. At `.ended`:
     answered only.
4. `freya_led` in the context report (with `freya_queue` and `freya_follow`).
5. **Not changed:** Watch alone without a phone, the importer, the queue, follow mode (Together).

## 4. Phone side
1. **Status-first open** (§2.7).
2. **The follower screen** ("Treino no relógio" / "Workout on the watch"), from the Freya gym components (top bar with
   the watch sign, set page, rest ring), reading only the last `live` and writing only commands: set (exercise, set dots
   from `done`, numbers editable before Registrar; every button enabled only when the Watch reported `freya_led`, §2.10;
   the Watch's apply rules refuse the rest), rest (countdown from `endsAt`, Pular,
   +30 s; **no phone vibration, notification or Live Activity**: the Watch holds the rest), menu (Pausar/Retomar,
   Encerrar), out of reach ("Relógio fora de alcance", buttons disabled, asking goes on), ended (closes).
3. **No phone workout** while following: no session row, no stored rest, no Together link (`gym_link` stays closed).
4. Commands, seq and settling (§2.9). **Unsent numbers:** when the Watch's workout ends, or the Watch refuses a `log`,
   while the phone holds numbers that weren't logged, the phone says so: "A última série não foi registrada" / "The
   last set wasn't logged" (on the ended screen, or on the set page after a refusal); the numbers are not sent again.
5. All new texts in PT and EN in `lib/lamaral/watch/strings.dart`.

## 5. Tests and device steps
- **Swift host tests:** each apply rule of §3 (applied, refused, replayed, stale rest, pause no-op, end in each phase,
  owner/session mismatch), `phoneSeq` restored from a session without it, the filled `live`, the context keys, the
  closed-session ack (M5).
- **Dart:** settling (applied / not applied / gone / timeout / retry same seq), status-first open and fall-backs,
  buttons gated on `freya_led` (a `live` with `canLog: true` from a Watch without it shows no button), the last set not
  logged (ended and refused), both devices' sets surviving two out-of-reach workouts in both import orders with the
  later end winning (§2.4), both-started cases of §2.4 that the phone decides, no writes while following (no session row, no handler),
  the follower in PT and EN at 1x and 3x on a small iPhone (no button covered), no vibration or notification, end
  question, out of reach, ended, read-only for an older Watch app. Every new test seen failing (mutation), as in step 4.
- **Device (iPhone + Ultra, TestFlight):** start on the Watch, open Freya → follower; log from each device alternately,
  wrist down and phone locked between sets; Pular and +30 s from the phone; end from the phone (one Health workout, the
  sets once on the server, one end time); end on the Watch while the phone shows it; phone out of reach mid-rest and
  back; start on both seconds apart; start on both out of reach, with sets on one only and on both.

## 6. Left out (said, not silent)
- "Continuar só no iPhone" (the Watch lost mid-workout): needs gym mode's lookups to skip Watch-imported sessions and a
  Revisar reason first.
- Merging two workouts that both have sets (§2.4).
- **Next build:** the Dashboard banner ("Treino no relógio · Acompanhar"), and "the side without sets gives way" when
  two workouts meet. Until then neither device ends the other's workout.
- Editing done sets, logging ahead or another set from the phone.
- HealthKit workout mirroring and heart rate on the phone.

## 7. Target, PRs and timing
**The target is Monday's build** (Mateus: "we definitely have plenty of time"). The build without step 5 (the switch PR
alone, start on the iPhone) is only the fallback.

Three PRs, in order, each opened when finished:
- **A. The Watch keeps commands until the iPhone confirms** (the switch review's M5), on top of `freya-link/switch-on`.
  It ships with the switch. Also: "Treinar só no relógio" shortened ("Só no relógio"), as it touches both edges of its
  Watch button.
- **B. Watch side:** apply rules, `phoneSeq`, the full `live`, `freya_led`, the end-time clamp, the Watch's own
  workout saved at once at Encerrar.
- **C. Phone side:** status first (asked before the id is published), `watchBusy` that keeps asking, the follower
  screen, commands. Early pictures in PT and EN before its code review.

The full Mac run on everything: Saturday evening.

## 8. Answered (as the plan proposed, with the approval)
1. While following, the phone may change the numbers before Registrar.
2. Pause works from the phone too.
3. Two workouts started out of reach, both with sets, stay two workouts (no merge).
