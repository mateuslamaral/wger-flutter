// sources: test/lamaral/watch/swift/harness.swift tool/lamaral/watch/FreyaWatchCore/Protocol.swift tool/lamaral/watch/FreyaWatchCore/Localizer.swift tool/lamaral/watch/FreyaWatchCore/SetFormat.swift tool/lamaral/watch/FreyaWatchCore/Session.swift tool/lamaral/watch/FreyaWatchCore/Queue.swift tool/lamaral/watch/FreyaWatchCore/Home.swift tool/lamaral/watch/FreyaWatchCore/Complication.swift
// Freya watch: set texts per unit type (§2.1.6), Crown bounds/steps, sync line, stale footer, Hoje states,
// complication snapshot (no weight/reps), HealthKit scopes (§7.1) and string-catalog coverage (§8).
import Foundation

let copy = basicCopy()
let day = copy.days[0]
func page(_ key: String) -> Page { day.pages.first { $0.key == key }! }
let sp = TimeZone(identifier: "America/Sao_Paulo")!

@main
struct FormatTests {
  static func main() {
    run("planned set texts (PT)") {
      let u = copy.units
      let cases: [(String, String)] = [
        ("101:1", "12 × 40 kg"), ("102:1", "8–10 × 60 kg"), ("105:1", "45 s"), ("106:1", "8–10 × peso corporal"),
        ("107:1", "Até a falha × 4 anilhas"), ("108:1", "500 m · 10 km/h"),
      ]
      for (k, want) in cases {
        let got = SetFormat.planned(page(k), u, PT)
        check(got == want, k, "got \(got)")
      }
      check(SetFormat.target(page("102:1"), PT) == "RiR 2" && SetFormat.target(page("101:1"), PT) == nil, "RiR target, as on the iPhone")
      var p = page("102:1")
      p.rir = 1; p.rirMax = 2
      check(SetFormat.target(p, PT) == "RiR 1–2", "RiR range")
      p.rir = nil; p.rirMax = nil; p.rpe = 8.5
      check(SetFormat.target(p, PT) == "RPE 8,5", "RPE decimal comma")
    }

    run("more unit combinations") {
      let u = copy.units
      var p = page("102:1")
      p.repsMax = nil
      p.repsUnitId = 7; p.weight = nil
      check(SetFormat.planned(p, u, PT) == "Máx. repetições", "max reps alone")
      p.repsUnitId = 2; p.weight = 40
      check(SetFormat.planned(p, u, PT) == "Até a falha × 40 kg", "failure × kg")
      p.repsUnitId = 1; p.reps = 8; p.weight = 60; p.weightUnitId = 2
      check(SetFormat.planned(p, u, PT) == "8 × 60 lb", "lb")
      p.weightUnitId = 1; p.weight = nil
      check(SetFormat.planned(p, u, PT) == "8 repetições" && SetFormat.planned(p, u, EN) == "8 reps", "reps only")
      p.weight = 60; p.weightMax = 70
      check(SetFormat.planned(p, u, PT) == "8 × 60–70 kg", "weight range")
      p = page("106:1"); p.reps = 10; p.repsMax = nil; p.weight = 10
      check(SetFormat.planned(p, u, PT) == "10 × peso corporal +10 kg", "body weight + load")
      p = page("105:1"); p.repsUnitId = 4; p.reps = 2
      check(SetFormat.planned(p, u, PT) == "2 min", "minutes")
      p = page("108:1"); p.repsUnitId = 6; p.reps = 5; p.weightUnitId = 6; p.weight = 6.5
      check(SetFormat.planned(p, u, PT) == "5 km · 6,5 mph", "km + mph")
      p.repsUnitId = 99; p.weightUnitId = 99
      check(SetFormat.planned(p, u, PT) == "5 × 6,5", "unknown units render as a count with bare numbers")
    }

    run("logged values: decimal comma PT, point EN") {
      let v = SetValues(reps: 10, weight: 62.5, rir: 2)
      check(SetFormat.values(v, page("102:2"), copy.units, PT) == "10 × 62,5 kg", "PT")
      check(SetFormat.values(v, page("102:2"), copy.units, EN) == "10 × 62.5 kg", "EN")
      check(SetFormat.values(SetValues(reps: 15, weight: 4), page("107:1"), copy.units, PT) == "15 × 4 anilhas", "plates")
      check(SetFormat.values(SetValues(reps: 47), page("105:1"), copy.units, PT) == "47 s", "seconds")
      check(NumberText.format(1.25, .pt) == "1,25" && NumberText.format(60, .pt) == "60" && NumberText.format(0.5, .en) == "0.5",
            "numbers")
      check(NumberText.format(3e9, .en) == "3000000000", "a whole number past 2^31 (Int64, not a 32-bit Int)")
      let huge = NumberText.format(1e300, .en)
      check(!huge.isEmpty && !huge.hasSuffix(".") && NumberText.format(.infinity, .en) == "inf"
              && NumberText.format(.nan, .en) == "nan", "too large for Int64, or not finite: no trap")
    }

    run("big set display") {
      let u = copy.units
      func d(_ k: String) -> SetDisplay {
        let p = page(k)
        return SetFormat.display(SetValues(reps: p.reps, weight: p.weight, rir: p.rir), p, u, PT, showRange: true)
      }
      check(d("102:1") == SetDisplay(main: "8–10 × 60", unit: "kg", caption: nil), "reps × kg", "\(d("102:1"))")
      check(d("106:1") == SetDisplay(main: "8–10", unit: "reps", caption: "Peso corporal"), "body weight", "\(d("106:1"))")
      check(d("105:1") == SetDisplay(main: "45", unit: "s", caption: nil), "timed", "\(d("105:1"))")
      check(d("107:1") == SetDisplay(main: "4", unit: "anilhas", caption: "Até a falha"), "failure × plates", "\(d("107:1"))")
      check(d("108:1") == SetDisplay(main: "500", unit: "m", caption: "10 km/h"), "distance + speed", "\(d("108:1"))")
      let logged = SetFormat.display(SetValues(reps: 10, weight: 62.5), page("102:2"), u, PT, showRange: false)
      check(logged == SetDisplay(main: "10 × 62,5", unit: "kg", caption: nil), "inherited", "\(logged)")
    }

    run("Ajustar fields and Crown bounds/steps") {
      let f = { (k: String) in Crown.fields(page(k), copy.units, plateStep: copy.plateStep).map(\.label) }
      check(f("102:1") == ["REPS", "KG", "RiR"], "reps × kg + RiR, the iPhone's words", "\(f("102:1"))")
      check(f("105:1") == ["Tempo"], "timed, no weight", "\(f("105:1"))")
      check(f("106:1") == ["REPS", "Carga extra", "RiR"], "body weight", "\(f("106:1"))")
      check(f("107:1") == ["REPS", "Anilhas"], "plates", "\(f("107:1"))")
      check(f("108:1") == ["Distância", "Velocidade"], "distance + speed", "\(f("108:1"))")
      let reps = Crown.reps, w = Crown.weightField(.kg, plateStep: 2.5), rir = Crown.rir, sec = Crown.seconds
      check(reps.min == 0 && reps.max == 100 && reps.step == 1, "reps 0–100 step 1")
      check(w.min == 0 && w.max == 500 && w.step == 2.5, "weight 0–500 step 2,5")
      check(rir.min == 0 && rir.max == 5 && rir.step == 0.5, "RIR 0–5 step 0,5")
      check(sec.min == 0 && sec.max == 3600 && sec.step == 5, "seconds 0–3600 step 5")
      check(reps.adjust(100, detents: 1) == 100 && reps.adjust(0, detents: -1) == 0 && reps.adjust(8, detents: 2) == 10, "reps")
      check(w.adjust(60, detents: 1) == 62.5 && w.adjust(500, detents: 3) == 500 && w.adjust(1, detents: -1) == 0, "weight")
      check(w.snap(62.4) == 62.5 && w.snap(-3) == 0 && w.snap(731) == 500, "weight snap")
      check(rir.adjust(2, detents: 1) == 2.5 && rir.adjust(5, detents: 1) == 5, "rir")
      check(sec.adjust(45, detents: 1) == 50 && sec.snap(3601) == 3600, "seconds")
      check(Crown.weightField(.kg, plateStep: 1.25).adjust(60, detents: 1) == 61.25, "plateStep from the copy")
      check(reps.adjust(nil, detents: 1) == 1, "nil starts at min")
      let lb = Crown.weightField(.lb, plateStep: 2.5)
      check(lb.step == 5 && lb.adjust(135, detents: 1) == 140, "lb steps by 5 lb, not the kg plate step")
      check(Crown.minutes.step == 0.5 && Crown.minutes.max == 60 && Crown.minutes.adjust(2, detents: 1) == 2.5, "minutes 0,5")
    }

    let now = iso("2026-12-17T17:30:00.000Z")  // 14:30 in São Paulo
    run("sync line texts (PT + EN, plural, relative day)") {
      let s = { (p: Int, r: Int, at: String?) in
        Home.syncLine(pendingLogs: p, review: r, lastAckAt: at.map(iso), now: now, tz: sp, PT)
      }
      check(s(0, 0, "2026-12-17T17:02:00.000Z") == "Sincronizado 14:02", "today", "\(String(describing: s(0, 0, "2026-12-17T17:02:00.000Z")))")
      check(s(0, 0, "2026-12-16T17:02:00.000Z") == "Sincronizado ontem, 14:02", "yesterday")
      check(s(0, 0, "2026-12-12T17:02:00.000Z") == "Sincronizado 12/12, 14:02", "other day")
      check(s(3, 0, nil) == "3 séries ainda não sincronizadas", "pending plural")
      check(s(1, 0, nil) == "1 série ainda não sincronizada", "pending singular")
      check(s(2, 1, nil) == "1 série para revisar no iPhone", "review first")
      check(s(0, 2, nil) == "2 séries para revisar no iPhone", "review plural")
      check(s(0, 0, nil) == nil, "nothing yet")
      let e = Home.syncLine(pendingLogs: 0, review: 0, lastAckAt: iso("2026-12-16T17:02:00.000Z"), now: now, tz: sp, EN)
      check(e == "Synced yesterday, 14:02", "EN", "\(String(describing: e))")
      check(Home.syncLine(pendingLogs: 1, review: 0, lastAckAt: nil, now: now, tz: sp, EN) == "1 set not synced yet", "EN one")
      // local midnight boundary: 02:30Z on the 17th is still the 16th in São Paulo
      check(Home.syncLine(pendingLogs: 0, review: 0, lastAckAt: iso("2026-12-17T02:30:00.000Z"), now: now, tz: sp, PT)
            == "Sincronizado ontem, 23:30", "local day")
    }

    run("stale footer after 24 h") {
      let u = iso("2026-12-12T13:00:00.000Z")
      check(Home.staleFooter(updatedAt: u, now: now, tz: sp, PT) == "rotina de 12/12", "PT")
      check(Home.staleFooter(updatedAt: u, now: now, tz: sp, EN) == "routine from 12/12", "EN")
      check(Home.staleFooter(updatedAt: now - 24 * 3600, now: now, tz: sp, PT) == nil, "exactly 24 h: not stale")
      check(Home.staleFooter(updatedAt: now - 24 * 3600 - 1, now: now, tz: sp, PT) != nil, "24 h + 1 s: stale")
    }

    run("Hoje states") {
      var d = WatchData()
      var q = EventQueue()
      check(Home.state(d, queue: q, now: now) == .firstUse, "first use")
      d.meta.wiped = true
      check(Home.state(d, queue: q, now: now) == .loggedOut, "after wipe")
      d.meta.notOptedIn = true
      check(Home.state(d, queue: q, now: now) == .notOptedIn, "signed in on the phone, opt-in off (device check 2026122802)")
      d.meta.notOptedIn = false
      d.copy = copy; d.meta.wiped = false
      check(Home.state(d, queue: q, now: now) == .training(day), "training day")
      check(Home.exerciseNames(day) == ["Supino reto", "Rosca direta", "Tríceps corda", "Prancha", "Barra fixa", "Leg press",
                                        "Esteira"], "exercise list")
      var rest = copy
      rest.today = try JSONDecoder().decode(TodayRef.self, from: Data(#"{"dayId":12,"iteration":2}"#.utf8))
      d.copy = rest
      check(Home.state(d, queue: q, now: now) == .restDay(next: copy.days7[2]), "rest day → next Treino B")
      check(Home.weekday(day: copy.days7[2].date, PT) == "Sábado", "weekday of 2026-12-19")
      check(Home.otherDays(copy).map(\.dayId) == [11], "Outro treino lists training days")
      var other = SessionEngine.event(.sessionOpen, try SessionEngine.start(copy: copy, dayId: 11, now: now, ids: FakeIDs().next).0,
                                      log: nil, now: now)
      other.owner = "9@aaaaaaaa"
      try q.enqueue(other, ownerName: "Bia", now: now)
      d.copy = copy
      check(Home.state(d, queue: q, now: now) == .ownerMismatch(name: "Bia"), "owner mismatch")
      check(PT.t("Entre como %@ no iPhone.", "Bia") == "Entre como Bia no iPhone.", "mismatch text")
    }

    run("complication snapshot: allow-listed keys, no weight/reps/exercise") {
      var q = EventQueue()
      let ids = FakeIDs()
      var (s, _) = try SessionEngine.start(copy: copy, dayId: 11, now: now, ids: ids.next)
      SessionEngine.log(&s, values: SetValues(reps: 10, weight: 62.5), now: now, ids: ids.next)
      let snapRunning = ComplicationSnapshot.make(copy: copy, queue: q, running: s)
      let close = SessionEngine.end(&s, now: now + 600)
      try q.enqueue(close, ownerName: "Ana", now: now)
      let snapDone = ComplicationSnapshot.make(copy: copy, queue: q, running: s)
      check(snapRunning.session?.dayName == "Treino A" && snapRunning.session?.start == now, "running session")
      check(snapDone.session == nil && snapDone.week == Week(done: 2, target: 4) && snapDone.closed == ["2026-12-17"]
            && snapDone.zone == "America/Sao_Paulo", "phone count + the unconfirmed close's local day, copy zone")
      for snap in [snapRunning, snapDone] {
        let obj = try JSONSerialization.jsonObject(with: try snap.data())
        let keys = allKeys(obj)
        check(keys.isSubset(of: ComplicationSnapshot.allowedKeys), "allow-list", "\(keys.subtracting(ComplicationSnapshot.allowedKeys))")
        for bad in ["weight", "reps", "repetitions", "rir", "exercise", "pages", "routine", "ownerName"] {
          check(!keys.contains { $0.lowercased().contains(bad.lowercased()) }, "no \(bad) key")
        }
        let text = String(decoding: try snap.data(), as: UTF8.self)
        for name in Home.exerciseNames(day) { check(!text.contains(name), "no exercise name \(name)") }
        check(!text.contains("62.5") && !text.contains("Ana"), "no weight value, no owner name")
      }
      check(ComplicationSnapshot.appGroup == "group.org.lamaral.wger.watch", "watch-only App Group")
      for z in ["", "Not/AZone"] {
        var bad = copy
        bad.zone = z
        let snap = ComplicationSnapshot.make(copy: bad, queue: EventQueue(), running: nil)
        let decoded = ComplicationSnapshot.decode(try snap.data())
        check(snap.zone == TimeZone.current.identifier && decoded != nil,
              "invalid zone '\(z)' → the watch's zone, snapshot still decodes")
      }
    }

    run("set counts: plural by the total (PT-BR one = 0..1)") {
      check(SessionEngine.countText(done: 1, total: 1, logged: false, PT) == "1 de 1 série", "1 de 1 série")
      check(SessionEngine.countText(done: 10, total: 12, logged: false, PT) == "10 de 12 séries", "10 de 12 séries")
      check(SessionEngine.countText(done: 0, total: 1, logged: true, PT) == "0 de 1 série registrada", "registrada")
      check(SessionEngine.countText(done: 3, total: 4, logged: true, PT) == "3 de 4 séries registradas", "registradas")
      check(SessionEngine.countText(done: 1, total: 1, logged: false, EN) == "1 of 1 set", "EN one")
      check(SessionEngine.countText(done: 2, total: 5, logged: true, EN) == "2 of 5 sets logged", "EN other")
    }

    run("HealthKit scopes equal plan §7.1") {
      check(HealthScopes.share == ["HKWorkoutTypeIdentifier"], "share")
      check(HealthScopes.read == ["HKQuantityTypeIdentifierHeartRate", "HKQuantityTypeIdentifierActiveEnergyBurned"], "read")
    }

    run("string catalog: every §8 watch string, EN fallback, plural variants") {
      let plan8 = ["Hoje", "Iniciar treino", "Outro treino", "Treino de hoje", "Escolher outro treino",
                   "Série %lld de %lld", "%lld concluída(s)", "Registrar", "Ajustar", "REPS", "KG", "LB",
                   "Meta %@", "Última: %@", "Próxima: %@", "Descanso", "Descanso acabou", "Próxima série", "Pular",
                   "Pular exercício", "+30 s", "Anterior", "Próximo", "Até a falha", "Máx. repetições", "Tempo",
                   "peso corporal", "Carga extra", "Anilhas", "Distância", "Velocidade", "RiR %@", "Aquecimento",
                   "Superset · %lld de %lld", "Encerrar", "Pausar", "Retomar", "Bloquear", "Encerrar treino",
                   "Encerrar o treino?", "Voltar", "Começar", "Não salvar",
                   "As séries registradas são mantidas.", "%lld de %lld séries", "Em andamento", "Treino retomado",
                   "%lld séries ainda não sincronizadas", "%lld séries para revisar no iPhone", "Sincronizado %@",
                   "rotina de %@", "Abra a Freya no iPhone para começar", "Entre na Freya no iPhone",
                   "Esta rotina é de outra conta. Entre como %@ no iPhone.", "Permita a frequência cardíaca no app Saúde",
                   "%lld/%lld treinos"]
      let keys = Set(PT.keys)
      for k in plan8 {
        check(keys.contains(k), "key \(k)")
        check(EN.raw(k, count: 2) != nil && EN.raw(k, count: 2) != "", "EN for \(k)")
      }
      check(PT.t("%lld concluída(s)", 1) == "1 concluída" && PT.t("%lld concluída(s)", 3) == "3 concluídas", "plural PT")
      check(PT.t("Série %lld de %lld", 2, 4) == "Série 2 de 4" && EN.t("Série %lld de %lld", 2, 4) == "Set 2 of 4", "Série")
      check(PT.t("Superset · %lld de %lld", 1, 2) == "Superset · 1 de 2", "superset tag")
      check(PT.raw("Descanso acabou", count: nil) == "Descanso acabou", "rest alert text fixed")
    }

    run("one look on iPhone and Watch (design review 2027-01-01): margin, count, marks") {
      check(WatchLook.margin(screenWidth: 187) == 8 && WatchLook.margin(screenWidth: 162) == 8, "8 pt on 40–42 mm")
      check(WatchLook.margin(screenWidth: 198) == 8, "8 pt on 45 mm (198 pt)")
      check(WatchLook.margin(screenWidth: 205) == 12 && WatchLook.margin(screenWidth: 208) == 12, "12 pt on Ultra and 46 mm")
      check(WatchLook.count(2, of: 3) == "2/3" && WatchLook.count(6, of: 8) == "6/8", "2/3, as on the iPhone")
      let five: [DotState] = [.done, .done, .current, .todo, .todo]
      check(WatchLook.marks(five) == five, "up to 5 sets: a mark per set")
      let eight: [DotState] = [.done, .done, .done, .done, .done, .current, .todo, .todo]
      check(WatchLook.marks(eight) == [.current], "more than 5: one crimson mark, the count says the rest")
      check(WatchLook.marks([]) == [], "warm-up: none")
      for gone in ["Encerrar agora?", "Voltar ao treino", "Previsto: %@", "RIR %@", "Repetições", "Peso (kg)"] {
        check(!Set(PT.keys).contains(gone), "old word \(gone) gone from the catalog")
      }
      check(EN.t("RiR %@", "2") == "RiR 2" && EN.t("Encerrar o treino?") == "End the workout?", "EN words")
    }

    run("rest page elapsed: total minutes, never an hour field (keeps the 40 mm clock visible next to ⋯)") {
      check(SetFormat.minutesClock(0) == "0:00", "zero")
      check(SetFormat.minutesClock(59.9) == "0:59", "under a minute, seconds truncated")
      check(SetFormat.minutesClock(720) == "12:00", "12 minutes")
      check(SetFormat.minutesClock(3599) == "59:59", "last second before an hour")
      check(SetFormat.minutesClock(3780) == "63:00", "past an hour: 63:00, not 1:03:00")
      check(SetFormat.minutesClock(-5) == "0:00", "never negative")
      check(SetFormat.minutesClock(.nan) == "0:00" && SetFormat.minutesClock(.infinity) == "0:00", "not finite: no trap")
      check(SetFormat.minutesClock(3e9) == "50000000:00", "past 2^31 seconds (Int64, not a 32-bit Int)")
      check(SetFormat.minutesClock(1e300) == "52596000:00", "too large for Int64: capped, no trap")
    }

    finish()
  }
}
