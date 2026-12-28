# Freya watch ↔ phone protocol v1 (health runbooks/freya-watch-complications-PLAN.md v5 §3)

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
`{ "v": 1, "kind": "wipe", "scope": "routine" | "all", "optIn": false? }` — replaces the stored context (which held the weights).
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
  - `updateContext` (arg: String json, a copy or a wipe) → null; error `WC_ERROR` with the message.
  - `transferAck` (arg: String json, kind ack) → null.
  - `startWatchApp` → `"started" | "unavailable" | "notInstalled"` (waits ≤ 2.5 s for WC activation, then ≤ 6 s for
    HealthKit → `unavailable`; HealthKit error 550 → `notInstalled`).
- Native → Dart: `inboxChanged` (no args) after each written file, only if an engine/channel exists (else Dart finds
  the files on its next start/resume scan).

## 7. Logging (W-F9)
Neither side logs payloads, names, reps or weights: only ids, kinds, counts and fixed reason codes.
