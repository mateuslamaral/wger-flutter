# Freya watch ↔ phone protocol v1 + v2 link (health runbooks/freya-watch-complications-PLAN.md v5 §3; §8: runbooks/freya-phone-watch-interaction-REVIEW.md §4.2, §4.7)

Binding for `tool/lamaral/watch/**` (watch, Swift), `tool/lamaral/swift/watch/**` (phone native) and
`lib/lamaral/watch/**` (phone Dart). Golden files: `test/lamaral/watch/fixtures/*.json` (read by the Dart tests and the
Swift tests; a change here changes them in the same commit).

## Common rules
- Every JSON object is **strict**: exactly the listed keys (optional keys may be absent or `null`), no extras.
- Dates: ISO 8601 UTC with milliseconds and `Z` (`2026-12-17T14:02:05.123Z`); `date`-only fields `YYYY-MM-DD` (local day).
- Ids of sessions, logs and events: **UUID v7**, lowercase, 36 chars (`^[0-9a-f]{8}-[0-9a-f]{4}-7[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$`).
- Numbers: reps/weight/rir are JSON numbers (may be fractional); ids are integers.
- `owner` = `"<wgerUserId>@<first 8 hex of sha256(serverUrl without trailing slash)>"`, e.g. `"7@3f2a9c1e"`.
- WatchConnectivity carries **one string** per message so both sides parse the same bytes:
  - application context (phone → watch): `["freya": "<json>"]`
  - userInfo (watch → phone events): `["freya_event": "<json>"]`
  - userInfo (phone → watch ack only, when no export is due): `["freya": "<json>"]` (same shape as the context)
  - message (watch → phone nudge): `["nudge": 1]`, reply `["ok": 1]`.

## 1. Phone → watch: the copy (`kind: "copy"`)
```
{ "v": 1, "kind": "copy",
  "owner": "7@3f2a9c1e", "ownerName": "Ana",
  "updatedAt": "<iso>", "zone": "America/Sao_Paulo", "locale": "pt",
  "routine": { "id": 3, "name": "Hipertrofia" } | null,
  "days": [ { "dayId": 11, "name": "Treino A", "iteration": 2, "isRest": false, "pages": [Page…] } ],
  "today": { "dayId": 11, "iteration": 2 } | null,
  "week": { "done": 2, "target": 4 },
  "days7": [ { "date": "2026-12-17", "dayName": "Treino A" | null, "isRest": false } ],   // 7 entries, today first
  "plateStep": 2.5,
  "units": { "reps": [ { "id": 1, "name": "Repetitions", "type": "reps" } ],
             "weight": [ { "id": 1, "name": "kg", "type": "weight" } ] },
  "acked": [ { "id": "<uuid>", "rev": 1 } ],
  "lastAckAt": "<iso>" | null,
  "review": 0 }
```
Page (one per planned set of the day, same walk and keys as `GymStateNotifier.calculatePages`, log pages only):
```
{ "key": "123:2", "slotEntryId": 123, "slotIndex": 0, "isSuperset": false,
  "type": "normal",            // upstream SlotEntryType .name: normal|warmup|dropset|myo|partial|forced|tut|iso|jump
  "exerciseId": 45, "exerciseName": "Supino reto", "setNr": 2, "setsTotal": 4,
  "reps": 8 | null, "repsMax": 10 | null, "repsUnitId": 1,
  "weight": 60 | null, "weightMax": null, "weightUnitId": 1,
  "rir": 2 | null, "rirMax": null, "rpe": null,
  "restSeconds": 90 | null }
```
Unit `type` values: reps units → `reps | failure | maxReps | seconds | minutes | meters | kilometers | miles | other`;
weight units → `kg | lb | bodyweight | plates | kmh | mph | other`. Mapping by id (live server 2026-12-16): reps
1 reps, 2 failure, 3 seconds, 4 minutes, 5 miles, 6 kilometers, 7 maxReps, 8 meters; weight 1 kg, 2 lb, 3 bodyweight,
4 plates, 5 kmh, 6 mph. Unknown id → `other` (rendered with its `name`).

`acked` = ids whose ledger state is final (`uploaded`, `tombstone`, resolved) and changed in the last 14 days (the
context replaces the previous one, so the list is cumulative). The watch deletes queue entries whose `(id, rev)` is
acked with `rev >= queued rev`; unknown ids are ignored. `lastAckAt` = time of the newest server-confirmed ack (the
watch's `Sincronizado …` line). `review` = count of rejected/quarantined items for this owner waiting in `Revisar`.

Size guard: the encoded string ≤ 64 KiB, else `days` keeps only today's day (and `today`).

## 2. Phone → watch: wipe (`kind: "wipe"`) — security review W-F4
`{ "v": 1, "kind": "wipe", "scope": "routine" | "all", "optIn": false?, "unsent": int? }` — replaces the stored context (which held the weights).
- `"optIn": false` (optional, either scope; any other value is a parse error): the phone is signed in but
  this account has not turned on `Usar o Apple Watch` (W-F5). Hoje shows `Ative o relógio na Freya do iPhone` /
  `Configurações › Usar o Apple Watch` instead of `Entre na Freya no iPhone` (device check, build 2026122802). Sent
  for the opt-in being off or turned off, and by `Desligar relógio` while signed in (scope `all`). After a full wipe
  the phone sends later wipes as `all` with the new reason (a routine wipe must not replace a full one that may not
  have arrived). A logout, owner change or cold start logged out sends the plain wipe.
- `routine`: delete the routine copy and the complication snapshot; **keep the event queue**. Sent on owner mismatch,
  when the current account has not opted in (`Usar o Apple Watch`, W-F5), and on a cold start in `loggedOut`.
- `all`: also delete the event queue and end a running session without saving to Health. Sent **only** after the
  confirmed logout warning (W-D11) or by `Desligar relógio` (after the phone showed 0 pending). Until the next copy,
  any later wipe is sent as `all` too (with its own `optIn`), so it never replaces a full wipe still in flight; the
  watch has no copy and an empty queue by then, so nothing more is lost.
- `"unsent"` (optional, 0–100000; any other value is a parse error): sent only by `Desligar relógio`, and only to a
  watch that has reported its queue (§4, `freya_queue`): an older watch rejects the key and would drop the whole
  wipe. It is the count of events the phone showed (0: turn-off waits for nothing pending). A watch whose queue holds
  more keeps it, its transfers and a workout in progress (they were never shown, so never agreed to be lost; ending
  the workout would drop its heart rate) and drops only the copy, as a routine wipe would. A report the phone can't
  read counts as an unknown count: the wipe still carries `unsent: 0`. A routine wipe merged into a full one keeps the
  full one's `unsent`; the phone persists both as one value with the due wipe (`all` or `all:0`), so a kill can't
  separate them. The confirmed logout wipe never carries it.

## 3. Phone → watch: ack only (`kind: "ack"`)
`{ "v": 1, "kind": "ack", "acked": [ { "id", "rev" } ], "lastAckAt": "<iso>" | null, "review": 0 }` (null when no row
was server-confirmed yet, e.g. only resolved/tombstone ids) via `transferUserInfo`.

## 4. Watch → phone: events
```
{ "v": 1, "kind": "session_open" | "log_upsert" | "session_close",
  "owner": "7@3f2a9c1e", "id": "<event subject uuid>", "sentAt": "<iso>",
  "session": Session, "log": Log | null }
```
- `session_open`: `id` = session id, `log` null, session `rev` 1.
- `log_upsert`: `id` = log id, carries the full `session` (R2-4) and the `log`.
- `session_close`: `id` = session id, `log` null, session with `end` (and `impression`), session `rev` ≥ 2.
Session: `{ "id", "routineId": int, "dayId": int, "iteration": int, "start": "<iso>", "end": "<iso>"|null,
"impression": "1"|"2"|"3"|null, "rev": int }` (impression strings = upstream `WorkoutImpression` DB values; null →
the phone writes the upstream default).
Log: `{ "id", "sessionId", "pageKey": "123:2", "slotEntryId": int, "exerciseId": int, "routineId": int, "iteration": int,
"repetitions": num|null, "repetitionsTarget": num|null, "repetitionsUnitId": int, "weight": num|null,
"weightTarget": num|null, "weightUnitId": int, "rir": num|null, "rirTarget": num|null, "date": "<iso>", "rev": int }`.
- Re-logging an edited set: same log `id`, `rev + 1`. Discarded (`Não salvar`) only affects Health; logs stay (W-D12).
- The watch re-sends every un-acked event after 24 h (and on each app launch that finds it older than 24 h).
- **Queue report:** the watch's application context holds `freya_queue` = `{ "v": 1, "kind": "queue", "count": n }`
  (n 0–100000: events waiting for the server's confirmation, including those not yet delivered), updated when the
  count changes and after activation. WatchConnectivity keeps the latest across launches; an older phone ignores it.
  Since the switch PR the same context also holds `freya_follow` = `"1"` (both keys sent together, the context is
  replaced whole): this watch app follows a workout the phone leads (§8). An older app has none. Step 5 adds
  `freya_led` = `"1"`: this watch applies the phone's commands to its own workout (Watch-led, §8). A key's value
  never changes; a new ability gets a new key.
  The phone's `Desligar relógio` counts the larger of its own unconfirmed items and `count`, so it waits for sets
  still on the watch. The logout warning (W-D11) adds a line with `count` (which can include the phone's own items:
  they are not added up), or says the count is unknown when the report can't be read. Only what the phone itself
  would delete makes the logout wipe `all`: when only the watch reports items, the dialog says they stay on the watch
  and the logout wipes just the routine, as it did before the report. A stale report (the watch out of reach since) only makes the phone wait longer; the watch
  checks its real queue against the wipe's `unsent` (§2).

## 5. Phone checks (import, §3.3)
Strict parse at **every** level (W-F2): exact keys in nested objects too, finite numbers only, strings bounded
(`ownerName` ≤ 64 chars, names ≤ 120);  `owner` == current; no date > now + 10 min or older than 30 days; reps 0–100 (seconds ≤ 3600,
distance ≤ 100000), weight 0–500, unit ids known to the copy's unit list; ledger by `(id, rev)`.

## 6. Phone: native bridge ↔ Dart (`MethodChannel('org.lamaral.freya/watch')`)
Native = `tool/lamaral/swift/watch/freya_watch_plugin.swift` (Runner; `FreyaWatchBridge` owns `WCSession.default`,
activated by hook H8 before the engine starts). Dart = `lib/lamaral/watch/channel.dart`.
- One directory `<Application Support>/freya_watch/` (W-F1) holds `inbox/`, `imported/`, `quarantine/` and the ledger;
  native marks it **excluded from backup** (`isExcludedFromBackup`) before the first write and creates files with
  `NSFileProtectionCompleteUntilFirstUserAuthentication`. Native writes each received event string to
  `freya_watch/inbox/<receivedAtMillis>-<random>.json` (temp file in the same dir + atomic rename). Caps (W-F2): an
  event string > 16 KiB is dropped (counter only), and nothing is written while `inbox/` holds ≥ 2000 files or ≥ 8 MiB.
  Only `freya_event` userInfo and the `nudge` message are handled; every other WC callback/payload is ignored.
  Dart owns everything else. Application Support = Dart's `getApplicationSupportDirectory()`.
- Dart → native:
  - `status` → `{ "supported": bool, "paired": bool, "installed": bool, "reachable": bool, "activated": bool,
    "dropped": int }` (dropped = W-F2 cap/shape rejections since launch)
  - `updateContext` (arg: String json, a copy or a wipe) → null; error `WC_ERROR` with the message. It sets `freya`
    and keeps a `freya_live` / `freya_end` already in the context (§8).
  - `updateLinkContext` (arg: `{ "live": String | null, "end": String | null }`) → null; sets `freya_live` and
    `freya_end` (null removes one) and keeps `freya` (`FreyaWatchContext.with`, host-tested in `inbox_test.swift`).
  - `transferEnd` (arg: String json, kind end) → null; `transferUserInfo(["freya_end": json])`.
  - `transferAck` (arg: String json, kind ack) → null.
  - `transferLinkAck` (arg: String json, a link ack) → null; `transferUserInfo(["freya_ack": json])` (switch review M5).
  - `watchQueue` → the watch's `freya_queue` string or null (none, or WC not activated within 1 s); Dart parses it
    strictly (`parseWatchQueueReport`).
  - `watchFollows` → true only when the watch's context holds `freya_follow` = `"1"`; false for an older watch app,
    none yet, or WC not activated within 1 s.
  - `watchLed` → true only when the watch's context holds `freya_led` = `"1"` (step 5); false as `watchFollows`.
  - `startWatchApp` → `"started" | "unavailable" | "notInstalled"` (waits ≤ 2.5 s for WC activation, then ≤ 6 s for
    HealthKit → `unavailable`; HealthKit error 550 → `notInstalled`).
- Native → Dart: `inboxChanged` (no args) after each written file, only if an engine/channel exists (else Dart finds
  the files on its next start/resume scan).

## 7. Logging (W-F9)
Neither side logs payloads, names, reps or weights: only ids, kinds, counts and fixed reason codes.

## 8. The live link, protocol v2 (Together and Watch-led)
Formats and parsers (step 2 of the interaction review) and the phone's gym-mode driver (step 3b, off until the
watch follows, see **Gym mode drives the watch** below). Code:
`tool/lamaral/watch/FreyaWatchCore/Link.swift` (watch) and `lib/lamaral/watch/link.dart` (phone). Golden files:
`test/lamaral/watch/fixtures/link_*.json`, read by both `link_test` files. v1 (§1–§7) is unchanged: the copy, wipe, ack
and the events stay `"v": 1`.

**Stricter than v1:** every listed key is present, `null` when empty (no absent keys). `"v": 2`.

**Who receives what.** Each side parses exactly the kinds it receives and rejects the rest:

| Kind | Together (phone leads) | Watch-led (watch leads) | Parsed by |
|---|---|---|---|
| `live` | phone → watch; watch's reply to `cmd`/`status` | watch's reply to `status`/`cmd` | both |
| `cmd` | watch → phone: `log`, `skipRest`, `addRest`, `select`, `draft`, `pause`, `end` | phone → watch: `log`, `skipRest`, `addRest`, `pause`, `end` | phone: Together ops only; watch: Watch-led ops only |
| `status` | watch → phone | phone → watch | both |
| `idle` | watch's reply | watch's reply | phone only |
| `end` | phone → watch | (Watch-led ends with `cmd end`) | watch only |

**Wire.** `sendMessage` and its reply: one string under `freya` (`["freya": "<json>"]`). Context backup (Together):
`freya_live`, `freya_end` next to the copy's `freya`, all three sent together. Queued commands (Together):
`transferUserInfo(["freya_cmd": "<json>"])`. The phone's ack of queued commands it handled (switch review M5):
`transferUserInfo(["freya_ack": "<json>"])`, its own key, so an older watch ignores it. Each string ≤ 16 KiB.

```
ack    { "v": 2, "kind": "ack", "owner": "7@3f2a9c1e", "sessionId": "<uuid>", "seqs": [<int 1–1000000>, …] }
         1–500 distinct seqs, whole numbers; one per account and workout, at most 500 seqs each
```

```
live   { "v": 2, "kind": "live", "owner": "7@3f2a9c1e", "sessionId": "<uuid>", "routineId": 3, "dayId": 11,
         "iteration": 2, "setKey": "102:2" | null, "draft": Values | null, "canLog": true,
         "rest": { "endsAt": <int ms>, "total": <int s, 0–3600> } | null, "paused": false,
         "phase": "active" | "endPrompt" | "ended", "done": ["101:1", …], "lastSeq": 4,
         "unsent": 0, "workoutStart": <int ms>, "sentAt": <int ms>, "exercise": "Supino reto" | null,
         "draftEpoch": "9f3c2a1b7d4e6f80" | null, "draftRev": 3, "watchEdit": 2,
         "doneValues": { "101:1": Values, … } }
cmd    { "v": 2, "kind": "cmd", "op": "log"|"skipRest"|"addRest"|"select"|"draft"|"pause"|"end",
         "owner": "7@3f2a9c1e", "sessionId": "<uuid>", "seq": 5 | null, "setKey": "102:2" | null,
         "values": Values | null, "rest": <int ms> | null, "paused": bool | null, "saveToHealth": bool | null,
         "at": <int ms> | null, "base": { "epoch": "9f3c2a1b7d4e6f80", "rev": 3, "edit": 4 } | null }
end    { "v": 2, "kind": "end", "sessionId": "<uuid>", "save": true, "endedAt": "<iso>" }
status { "v": 2, "kind": "status" }
idle   { "v": 2, "kind": "idle", "unsent": 0 }
Values { "reps": num | null, "weight": num | null, "rir": num | null,     // each 0–100000, finite
         "weightUnit": <int, the copy's weightUnitId> | null }
```
- `sessionId`: any lowercase UUID (a phone-led session may not be v7). `setKey` = `<slotEntryId>:<n>`, the copy's page
  key; the phone's gym-mode page key `log:<slotEntryId>:<n>` drops `log:` (`watchLinkSetKey`). Part 2: an exercise
  added on the phone during the workout has keys `x<id>:<n>` (`id` 1–10 digits, unique in the session, never a slot
  entry id), so they never match a set of the copy; everywhere a set key goes (`setKey`, `done`, `doneValues`).
- **Same set, same values (part 2).** `draft` is the phone form's values for `setKey` (after the form loaded its last
  values), with `weightUnit`. `draftEpoch` (8–32 lowercase hex, made when the phone's link opens; `null` in the
  watch's own `live`s) and `draftRev` (0–1000000, per set, raised only by the phone's own changes to that set) name the
  phone's version of the shown set; `watchEdit` (0–1000000) is the last watch edit the phone applied to it.
  `doneValues`: the logged values of at most 100 sets, every key in `done`; the encoder drops the oldest first when
  the whole `live` would pass 16 KiB, never a `done` key. A set undone on the phone leaves `done`.
- **`cmd draft`** (Together, watch → phone, by message only, never queued, `seq` null): `setKey` + `values` + `base`
  (the `epoch`/`rev` it was based on, and `edit`, the watch's counter for that set, 1–1000000). The phone applies it
  only to the set on screen, not done, when epoch and rev still match and `edit` is above the last it applied; it
  then answers with a `live` whose `watchEdit` includes it. Watch edits don't raise `draftRev`. `base` is `null` for
  every other op. The watch's parser rejects `draft`, like `select`. A `live` without a `draft` (an overview, a rest)
  means the phone takes no edit of `setKey` now.
- **The newer values stay:** the phone keeps when gym mode last saved each set of a link session (`link_set_saved`,
  ledger v4: a new row or an edit of the set's row; a row it saved while the link opened counts as saved when the
  link learns of it). A watch `log` whose `at` is before that time doesn't change the row: it waits in Revisar
  (Manter replaces the phone's values). A newer watch `log` of the set that is applied takes the set's older ones out
  of Revisar. A late `end` keeps the session's late sets first only when the phone didn't save that set after the
  watch logged it; those stay in Revisar.
- **Units:** `values` in `log` and `draft`, `draft` in `live` and `doneValues` carry `weightUnit`; the phone saves a
  set in that unit, never converts.
- `done`: at most 500 set keys, no duplicates. `seq` 1–1000000, `lastSeq` 0–1000000.
- `seq` is `null` for `select` and only for it (step 4): a swipe is never queued or resent, so it takes no place in
  the sequence. Every other op needs one.
- `owner` in `cmd` (step 4): same form as the copy's and `live`'s. The phone applies a command only when it matches
  the signed-in account, and holds a late one only under its own owner, so one account's sets never reach another's
  Revisar.
- `workoutStart` and `sentAt` in `live` (step 4): whole ms, same range as rest ends. `workoutStart` is gym mode's
  start (the Health workout's start on the watch); `sentAt` is when this `live` was built. The watch orders `live`s by
  `sentAt` (an older one is ignored) and judges their age by it, never by arrival. `exercise`: the name of the set
  on screen, 1–120 characters, no control characters, or `null`.
- `unsent` (0–100000, in `live` and `idle`): sets waiting on the watch for its own road to the server (health review
  §4.9.4), shown by the phone before a wipe. The watch sends 0 until that road exists; added before any app used v2.
- **Each `cmd` op carries exactly its fields, the others `null`:** `log` → `setKey` + `values` + `at` (when the set was logged on the sending device, whole ms, same range as rest
  ends; the phone dates the row by it, live and when kept from Revisar); `skipRest`/`addRest` →
  `rest` (the `endsAt` of the rest the sender saw); `select` → `setKey`; `pause` → `paused` (the target state);
  `end` → `at`, the tap's time: Together (watch → phone, Encerrar's tap; Health stays the watch's own) and Watch-led
  (phone → watch, step 5). The `saveToHealth` form parses but no watch applies it: Encerrar always saves.
- **Rest ends** travel as whole milliseconds since 1970 on the sender's clock (2020-09-13 … 2100-01-01). The watch
  turns its `Date` into them with one function, `RestClock.millis` (rounded to the nearest), both when it builds `live`
  and when it checks a command's `rest` (`RestClock.matches`), so a `skipRest` applies only to the rest it names.
- A newer `v` is reported as `version` by the phone (it waits for an update), as in v1.

**The rest rule** (both apps, every mode): `RestRule.seconds` (Swift, `Session.swift`) = `watchRestRule` (Dart,
`link.dart`), tested against `fixtures/rest_rule.json`: planned > 0 → that rest; planned 0 → no rest; nothing planned
→ the default countdown when it is on, else no rest; never between the members of one superset round. The watch has no
default countdown of its own (the phone will resolve it into the copy's `restSeconds`), so on the watch today the rule
gives what `restsAfter` gave before.

**Transport on the phone** (`freya_watch_plugin.swift`, `channel.dart`; used by gym mode, `gym_link.dart`):
- Phone → watch: `sendLink(json)` sends `["freya": json]` by `sendMessage` and returns the watch's one-string reply,
  or `unreachable` / `timeout` (3 s) / `badReply` / `failed` / `unavailable`. Nothing is queued: the caller resends.
- Watch → phone, live: a `sendMessage` with exactly one `freya` string (≤ 16 KiB) goes to Dart as `linkMessage`; the
  handler set with `onLinkMessage` answers with one string, sent back under `freya`. No engine or no handler → an
  empty reply, which the watch counts as not delivered.
- Watch → phone, queued: a `transferUserInfo` with exactly one `freya_cmd` string goes to `freya_watch/cmd_inbox/`
  (same root, same backup exclusion and caps as the inbox, shape gate `v` 2 + `kind: "cmd"`) and fires
  `commandsChanged`. `drainQueuedWatchCommands` routes each one oldest first and deletes every file. Never the
  importer's inbox.
- `drainQueuedWatchCommands`: a file that doesn't parse goes to `quarantine/` (Revisar, Descartar); one that can't be
  read now (data protection) stays for the next drain.
- **Numbers:** every number outside `Values` is a whole JSON integer as written (`6`, never `6.0` or `6e0`), on both
  sides (`fixtures/link_number_forms.json`).
- **Phone handler order:** a command is applied, then its `seq` is saved; a failed apply keeps it and the ones after
  it. Commands ahead of a gap are kept on disk (`commands/ahead-<sid>-<seq>.json`) across restarts; when the session
  closes, the `log`s among them go to Revisar. A row id is recorded in `link_rows` before the row is written, so a
  replay after a crash reuses it. A `log` for a set the plan lacks goes to Revisar (only Descartar).
  Gym mode hands the handler the rows it logged before the link opened (`phoneRows`, set key → row), so a watch
  `log` for one of those sets updates that row. After an exercise swap gym mode calls `updatePlan`, so later logs and
  late sets kept from Revisar use the new exercise.
  After `close()` a command is a late one (held, never applied). Kept-ahead files of a handler that is gone (the app
  stopped mid-session) go to Revisar at the next import scan; the logout warning counts them and the wipe deletes
  them. A handler counts as open before it reads its kept and held commands, so the sweep never moves one meanwhile.
  When that session's handler opens again (the workout still runs), the held sets it takes back into its sequence
  leave Revisar and apply in `seq` order, so no stale copy stays there to undo a newer edit. A held set it can't take
  back (the sequence already passed it, e.g. a set the plan lacked; or the store is full) stays in Revisar. A resolved late set (Manter or Descartar)
  marks **only its own seqs** done (`link_done`): a copy of one is a replay, an earlier seq still on its way is new
  and is held, and a handler passes the done seqs in its sequence. Manter records its row in `link_rows`, so a later
  edit updates it. A held set's values file is written before its ledger row: a stop between the two leaves values
  without a row, which the next copy completes and the logout wipe deletes; a row found without its file (older
  data) is filled in by the next copy too.
- A late `log` (seq above what the phone applied, workout already ended) is held, never written by itself:
  Revisar lists it with Manter (one new row in its workout, or that day's) and Descartar. Held sets count in the
  Revisar number and the logout warning; the confirmed logout deletes them, their plans and the queued commands.
  Several late edits of one set are one item (the newest). Manter updates the phone's row for that set when it has
  one, else writes one row into its workout or a session of that calendar day (the set's routine first; a new one
  carries the routine day). A late set is dated when the phone held it: `cmd` carries no time of its own. A held
  payload that can't be read is shown with only Descartar; a late `log` of another account's plan isn't held.

**Gym mode drives the watch** (Together, step 3b; `lib/lamaral/watch/gym_link.dart`). **On** (`freyaTogetherProvider`
is true) since the switch PR: Mateus, Dec 31, for the internal TestFlight build tested at the gym on Jan 4. One switch
gates all of it (start, `live`, `end`, the context keys and the top bar's watch status), so turned off gym mode never
reaches the watch; at launch with it off, `freya_live` and
`freya_end` are taken out of the context (a context that would not change is never sent).
- **Start:** gym mode shown and initialized, iOS, opted in, signed in, and the phone **leads** (`freyaLinkLeads`,
  step 4): its page is past the start page, or a set is done. That covers Começar treino, the Dashboard, Continuar, a
  restore and a swipe; 5 min on the start page sends nothing. A restore sets the page and `workoutStart` together, so
  the link opens after it and finds the saved id. `startWatchApp` carries the led marker (`locationType = .unknown`,
  see the watch below), and is called only for a watch app that reported `freya_follow` (review M1: an older app
  starts a workout of its own when opened); without it the phone goes on alone. A watch app updated but not opened
  since has not reported yet: open Freya on the watch once after installing. The session id is the workout's own (the
  `sessionId` of a set already logged in it), else the one saved for this `workoutStart` (`freya_link_session`, so an
  app restart keeps it), else the workout session the app would join (one covering now, or the latest open one that
  started at most 5 h ago), else a new UUID v7. The workout session row is created before the session's first new set
  (the watch's or the phone's), not at the start. Then `startWatchApp`; anything but `started` → Phone alone. Gym
  mode's state when the link is ready counts, so a start moved meanwhile (Dashboard, restore) opens it anyway.
- **Same workout, new start:** "Começar treino" and the restore move `workoutStart` within the same day before the
  workout expires: the session stays (saved under the new start). Another day, an expired workout or a set of
  another session is another workout: when it still has this session's id (another day of the routine logged into
  the same workout session) the session goes on, else the old session ends and a new one opens. Closing a session
  removes the saved id only when it is its own.
- **Live:** sent on every change of what it carries (`sendLink` + `updateLinkContext(live:)`), resent every 5 s up to
  12 times until a reply settles it. `setKey` is the set on screen, on a rest or an overview the next one; `draft` its
  logged or planned values; `rest` the stored rest (`total` capped to 3600); `paused` false (gym mode has no pause);
  `phase` `endPrompt` on the session page; `lastSeq` the handler's; `unsent` 0.
- **Replies:** a `live` of this session → following ("Relógio acompanhando"); of another session → the watch runs its
  own workout ("Treino em andamento no relógio"); `idle` or no reply → sent again. Step 5: a busy watch is asked
  again every 5 s while gym mode shows (no longer a dead end), so the sign follows when its workout ends: the watch
  then follows this one, or answers `idle` and the phone goes on alone. Gym
  mode's top bar shows it on the set and rest pages: a watch icon after the workout's time inside its chip (crimson
  while following, grey with a stroke while the watch runs its own), its words read by VoiceOver after the time and
  shown on a long press (`FreyaGymTopBar`, the link's state in `link_state.dart`); nothing for Phone alone.
- **Watch → phone:** `status` and Together `cmd` (by message, or queued and drained on `commandsChanged` and at the
  start) are answered with this session's `live`; another session's `cmd` goes to Revisar. A watch `log` marks the
  page done with that row, dated by its `at`, and gym mode moves on when it shows that set; `skipRest` /
  `addRest` act as gym mode's own Pular / +30 s; `select` opens that set; `pause` stays on the watch.
- **The watch's `end`** (Encerrar, step 4 revision 4): sequenced like `log`, so it applies after every earlier
  command, and only for the open link session and its owner. The phone asks nothing: it closes the workout as its
  end page's Salvar does (the end page's feeling and comment kept) and leaves gym mode; the usual `end` goes back.
  `datetimeEnd` is `at`, or a phone set saved after it (its save time in the ledger, or its row's date, when its
  form opened), so that set stays inside the workout; never before the start. Health gets the watch's one workout
  (the phone writes none). A late `end` (no open handler)
  is kept as `commands/end-<sid>.json`, never in Revisar, and applied at once to the stored workout session by the
  same rules (no question; `datetimeEnd` as above, never before its start; a row the phone already ended stays; gym mode's saved
  progress of that workout is dropped, so it doesn't come back as running). Only while the row isn't stored yet (or
  gym mode still holds that workout) is it kept until that session's handler opens; the logout wipe deletes it and
  the import scan drops it after 2 days, the last resort. Closing the link clears what it last sent, so the same
  session reopened sends its `live` again.
- **The phone's own sets** are written on the same queue as the watch's commands (`phoneWrite`, 80_watch
  `link-write`): a set logged on both devices is one row, the later values win. "Adicionar série" on a set already
  done is a new row (the watch's later `log` of that set updates the newest). A new row's id is recorded before the
  row is written, as for the watch's logs. A set logged while the link opens waits for it (at most 10 s). Sets the
  link learns about late (saved without it after those 10 s, restored meanwhile) are registered as their sets' rows
  on the next change. The link's storage failing never stops the phone's write.
- **Late watch log:** dated by its `at`, it never replaces a stored rest that started after it, nor brings back a rest
  once a set logged after it exists (its rest may have been skipped with Pular).
- **Finish:** gym mode cleared (or another workout started) → `end` by `updateLinkContext(end:)` (the `live` leaves
  the context), `transferEnd` and `sendLink`; `save: true` when the end page saved it, `false` when it was left without
  saving (gym mode hidden first). The handler closes, so later commands go to Revisar. A watch busy with its own
  workout gets no `end`, only the `live` taken out of the context; a watch that never answered gets the `end` too.
- **Logout, `Desligar relógio`:** the running session closes without an `end`; `freya_live`, `freya_end` and
  `freya_link_session` are cleared. Its waiting commands go to Revisar (an expired login too), except at the confirmed
  logout: its wipe closes the link first, keeping none. An app that starts signed out clears the same three.

**The watch follows** (step 4; `FreyaWatchCore/Follow.swift`, host-tested in `follow_test.swift`; the app glue in
`AppModel.swift`, `Connectivity.swift`, `Workout.swift`, `FollowViews.swift`). The plan, with every rule and its
reason, is `tool/lamaral/watch/FOLLOW-PLAN.md` (revision 3).
- **State:** `follow.json` (`FollowData`): the followed session, the waiting led start, the outbox of commands and
  the book of sessions left with Encerrar, ended by the phone, and saved up to a time. It is written before every
  send. Follow mode never writes an event to the v1 queue.
- **Entering:** a led start (the marker) runs HealthKit at once and waits for a `live` at most ~2 min old by
  `sentAt`. "Aguardando o iPhone…" offers "Só no relógio" from 30 s (only by a tap) and ends the HealthKit
  session unsaved at 3 min. A led start while a workout is ending waits for the save. A start tile, the Action
  button or Hoje's Iniciar treino while following bring the followed workout forward instead of starting another.
  Hoje's Acompanhar shows for the context's `live` (this owner, at most 20 min old) when nothing runs here; it sends
  `status` first and follows the fresher of the reply and the context. A session that ended is followed again only
  by a `live` built after its end, and never while the watch's own `end` for it waits.
- **Each `live`:** any `live` of the session counts as contact (the timers restart), dated by its `sentAt`, never by
  its arrival; a fresh one closes the 20 min `status` check. One not newer by `sentAt` is
  ignored. One whose `lastSeq` is below the highest seq sent gets the uncovered commands resent. Otherwise the watch
  shows the phone's set, rest and done sets, and its rest alert fires only for a rest more than 2 s ahead. A `live`
  of a new session id while following splits the Health workout: the old part is saved (ending at the later of last
  contact and last use) only if a set was logged in it.
- **Commands:** `log`, `skipRest`, `addRest` and `end` are sent by message and queued (`freya_cmd`) with the next seq
  (above the highest sent, the phone's `lastSeq`, the outbox, the ones WatchConnectivity holds and the highest this
  watch ever sent in that session, kept 2 days). They wait until a
  `live` covers them; a closed session's wait for the phone's `ack` naming their seq. A finished transfer is not
  enough: WatchConnectivity calls it delivered even when the phone failed to store it (switch review M5). The phone
  acks each queued command once its drain has handled it (applied, held in Revisar, or already had); a delivered one
  no ack named is queued again every 24 h and given up 7 days after it was first queued. They count in `unsent` and
  in the Desligar check. Waiting more than 24 h without a transfer, they are queued again. `select` is sent only while
  reachable, without a seq. Registrar hides while the phone shows no set.
- **End:** the phone's `end` (the followed id only) or the 60 min timeout put the
  session in `ending` until HealthKit saved or discarded it; nothing else saves meanwhile, and a led start waits its
  turn. The phone's `end` asks nothing on the watch: it is carried out with the phone's choice and time whenever it
  arrives (message, userInfo, or the context read at launch after the watch was asleep, also after it was out of
  reach); its second copy saves nothing. `save: false` (the end page's Sem salvar) still saves a workout with a done
  set to Health (review M2: Sem salvar skips the phone's notes, never the sets), and discards only one with none. Sets
  logged on the watch meanwhile still go to the phone, which holds them in Revisar.
  A failed save keeps the workout and asks ("O Saúde não salvou o treino": Tentar de novo / Não salvar); only
  without Health permission is it discarded alone, and the watch says so. The same holds for the old part of a
  session switch, whose answer comes before the new part's Health workout starts: no new session runs meanwhile
  (not even after a relaunch), and a further switch waits until the old part is saved or answered. With no HealthKit session (and
  recovery done) it is saved from its start without heart rate, never once a save had started (recorded first in
  `follow.json`): then it finished before a crash. After a saved part, following the same session again starts
  the Health workout where that part ended.
- **Timers:** 20 min without contact or use: `status` to the phone when it is reachable (an `end` or `live` back
  is applied). Nothing is asked on the watch, with or without an answer: it keeps the workout until the phone's
  `end` arrives. 60 min: saved, ending at the later of last contact and last use.
- **Encerrar on the watch** ends the workout on both (Mateus): asked ("Encerrar agora?") only while sets are left
  (the day's, or the phone's set on screen, which may be in an exercise added on the phone),
  and it stays until answered. Encerrar ends that workout, full stop (Mateus, Dec 31): Health is saved at once,
  ending at the tap, and the summary shows without Salvar no Saúde / Não salvar (review M3: an unanswered choice
  saved nothing and held up the next led start). A failed save still asks ("O Saúde não salvou o treino"). A
  summary an earlier build left waiting (`stopped` in `follow.json`) is saved at the tap at the next launch. The
  phone gets `cmd end` with the next seq, after every waiting set. One plan (`FollowData.encerrar`) decides this.
- **Same set, same values (part 2, the watch):** the shown set takes the phone's `draft` and unit; a set with the
  phone's numbers never uses the watch's own last set. Done sets show `doneValues` (also when the phone edits one
  later); a set that leaves `done` is undone here. Sets the copy lacks (an exercise added on the phone, `x<id>`
  keys) show from the `live` alone and can be logged; `log` carries the page's unit. An Ajustar change goes as
  `cmd draft` (throttled to about three a second, the last always) with the phone's epoch/rev and the next edit
  number for that set (continued from `live.watchEdit`), only while the newest `live` carries a `draft` for it. Ajustar
  opened on a set without one (the phone on an overview, a rest, another set) sends `select` for it, also when the
  watch already shows it, so the phone goes to the set; an edit made meanwhile waits on the watch, shown, also after
  going back or moving on to another set, and goes as `cmd draft` once a `live` carries the set's `draft` (the phone's
  numbers don't replace it); it is dropped when the set is logged on either device. It keeps the phone's version of
  the set it was made on (the epoch and rev of the newest `live` naming that set in the current epoch, else rev 0 of
  the current epoch: a version from before the phone's link restarted counts as unknown):
  a `live` with another version (the phone changed the set since, or restarted) drops it, and the phone's numbers
  show (without a draft, those the set showed before the edit). A sent edit keeps showing until a
  `live` includes it, and is dropped when a `live` moves the rev or the epoch, or comes without a `draft` before
  including it: the set then shows the phone's numbers from before the edit. An edit without an answer, a swipe out of reach or a failed one: `status`
  when the phone is reachable again, then the newest such edit once more if its version still holds. While an old
  part is held or being saved, a `live` of yet another session is answered with `idle` (the phone keeps sending).
  "O Saúde não salvou o treino" taps the wrist when it appears.
- **Wipe:** during "Aguardando o iPhone" it ends the led start's HealthKit session. A full wipe discards the followed
  workout and deletes the waiting commands; any other (an expired login)
  stops following, keeps them and saves the workout if a set was logged in it. A `Desligar relógio` wipe whose count
  is below the events plus waiting commands keeps them all.
- **The watch's own workout** answers the phone's `live`, `status` and `cmd` with its own `live` (Core
  `LedCommands.live`): the shown set with its `draft` and `exercise`, `canLog` (the set is shown, not logged, no
  hold running, not `Encerrar agora?`), `lastSeq` = the last phone command applied (`phoneSeq`, kept in
  `session.json`), and `doneValues` of the latest 100 done sets. An older phone shows "Treino em andamento no
  relógio" and stops; step 5's phone follows it.
- **Status first (step 5, the phone):** before the link publishes an id of its own, gym mode's open asks `status`
  (≤ 3 s). A `live` of the signed-in account's own watch workout (not ended, not a session this phone led: the saved
  one or one in the ledger's link records), while no set is done on the phone, makes the phone follow it
  (`FreyaLinkState.watchLeads`): no `startWatchApp`, no `live`, no session, nothing written. Anything else: the phone
  leads as before. The phone never switches to following mid-workout. `watchLed` is asked right after the `status`
  answer, before gym mode is read again, so nothing is awaited between that read and the follow: a set logged on the
  phone meanwhile makes it lead.
- **The follower (`watch_follow.dart`, `watch_follow_screen.dart`, in place of gym mode's pages):** shows the
  watch's `live`, asks `status` every 3 s while it shows and the app is in front, and sends the taps as `cmd` by
  message only, one at a time, `seq` = above the watch's `lastSeq` and the last sent. A reply of the same session
  with `lastSeq` ≥ seq: applied; lower: refused (a `log` says "A última série não foi registrada"); `idle`, another
  session or `ended`: the workout ended (numbers typed and not logged say the same); no reply within 3 s: "Não enviado
  ao relógio", buttons wait for Tentar de novo (the same seq and payload). Buttons only with `freya_led`, whatever
  `canLog` says (an older watch app sends it true for its own workout): without it the follower only shows.
  - **Unsent:** any later `live` of the same workout whose `lastSeq` reached the unsent seq settles it (applied after
    all: no retry, no notice); it settles a `log` in flight the same way. An unsent pause, rest or end can be dropped
    (Descartar) and the buttons work again; an unsent `log` never can (Tentar de novo, or close and log it on the
    watch). A `log` in flight or unsent and not settled counts as not logged when the workout ends, edited or not.
  - **Shown:** the exercise's name is the watch's (`live.exercise`; a swapped exercise, or an older copy on the
    watch, is logged to that one), the phone's plan only when the watch sends none. The set number comes from
    `setKey`; the total, the diamonds and the next set come from the phone's plan when gym mode holds that routine
    day, otherwise only the number shows.
  - **The end page:** the watch sends `setKey` null in every phase but the active one (after the last set, after
    skipped exercises, and at `Encerrar agora?`). The phone says "Todas as séries feitas" only when it holds the
    plan of that routine day and every set of it is in `done`; otherwise "Encerrar o treino?". Either way Encerrar
    treino there sends `end` at once; from the menu it asks on the phone first (Voltar / Encerrar treino).
  - The phone writes nothing, and while it follows its own gym state shows nowhere: no workout notification, no rest
    or Freya Live Activity (`freyaGymQuietProvider`). An ended workout (`ended`, `idle` or another session) closes the
    follower and gym mode by itself; only "A última série não foi registrada" stays, as a notice, when a set was not
    logged. Its sets reach the phone with the watch's export.
  - **Stops following** (nothing sent, the watch's workout goes on): closing gym mode (the X; with an unsent set it
    asks first), logout, another account, Desligar relógio and a wipe. Opening gym mode again asks `status` again.
- **Two workouts out of reach, one session (§2.4):** the server joins a phone workout and the watch's own workout of
  one routine into one workout session (`freyaOpenWorkoutSession`), with both devices' sets and one Health workout
  (the watch's). The later end wins in both import orders: the watch's `session_close` never moves a stored end
  earlier (`_writeSession`), and the phone's end page ends at the page when this workout's sets there are later than
  the watch's end already stored.
- **Watch-led commands (step 5, `LedCommands.apply`, host-tested in `led_test.swift`):** applied only to the watch's
  own workout of the command's `owner` and `sessionId`, and only for a seq above `phoneSeq` (a lower or equal one is
  answered and changes nothing; a refused one leaves `phoneSeq` below it, so the reply says "not applied"). `log`:
  only the shown set, not logged, no hold, not `Encerrar agora?`, in the page's weight unit (or none); dated when the
  watch applies it, then its rest and taps as the watch's own Registrar. `skipRest` / `addRest`: only the rest the
  phone saw (`rest` = its `endsAt`). `pause`: the target state (already there: applied, no change). `end` (with
  `at`): the watch's own end at the phone's tap, clamped between the last logged set (or the start) and the watch's
  clock, saved to Health at once; at `ended` it is answered only.
- **Encerrar ends the watch's own workout and saves it to Health at once** (Mateus, Dec 31), on either device: no
  Salvar no Saúde / Não salvar; the summary shows "Salvando no Saúde…" until saved. A failed save keeps the workout
  and asks ("O Saúde não salvou o treino", Tentar de novo / Não salvar); without Health permission it is discarded
  and said once. A workout found ended at launch (the app stopped mid-save) is saved then, after recovery.
