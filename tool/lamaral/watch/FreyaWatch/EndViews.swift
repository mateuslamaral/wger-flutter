// End flow (plan v5 change #1; board 7, 8): `Encerrar agora?` → summary with `Salvar no Saúde` / `Não salvar`
// (destructive, confirmed) and the fixed line `As séries registradas são mantidas.` (W-D12). A workout followed from
// the iPhone shows the summary without the two buttons: ended on either device, it saves by itself.
import SwiftUI

struct EndConfirmView: View {
  @EnvironmentObject private var m: AppModel
  var body: some View {
    if let s = m.shown {
      let c = SessionEngine.counts(s)
      ScrollView {
        VStack(alignment: .leading, spacing: Theme.stackSpacing) {
          Text(m.L.t("Encerrar agora?")).font(.title3.bold())
          Text(SessionEngine.countText(done: c.done, total: c.total, logged: true, m.L))
            .font(.footnote)
            .foregroundStyle(Theme.secondary)
          Button { m.endWorkout() } label: { Text(m.L.t("Encerrar")) }
            .freyaButton()
            .padding(.top, 4)
          Button { m.backToWorkout() } label: { Text(m.L.t("Voltar ao treino")) }
            .freyaButton(.secondary)
        }
      }
      .navigationTitle(m.L.t("Encerrar"))
      .navigationBarBackButtonHidden(true)
    }
  }
}

struct SummaryView: View {
  @EnvironmentObject private var m: AppModel
  @State private var confirm = false
  @State private var busy = false

  var body: some View {
    if let s = m.shown {
      let c = SessionEngine.counts(s)
      let minutes = Int((SessionEngine.elapsed(s, now: m.now) / 60).rounded())
      let stats = [m.L.t("%lld min", minutes)] + (m.averageHeartRate.map { [m.L.t("%lld bpm méd.", Int($0.rounded()))] } ?? [])
      ScrollView {
        VStack(alignment: .leading, spacing: 4) {
          Text(SessionEngine.countText(done: c.done, total: c.total, logged: false, m.L)).font(.title3.bold())
          Text(stats.joined(separator: " · ")).font(.footnote).foregroundStyle(Theme.secondary)
          // The watch's own workout: its sets are kept whatever is chosen below. A followed one is saving to Health
          // now (it leaves once saved; a failure shows "O Saúde não salvou o treino"), so it says that instead.
          Text(m.L.t(m.summaryAsks ? "As séries registradas são mantidas." : "Salvando no Saúde…"))
            .font(.footnote)
            .foregroundStyle(Theme.secondary)
            .fixedSize(horizontal: false, vertical: true)
          // A followed workout (ended here or on the phone): nothing to answer.
          if m.summaryAsks {
            VStack(spacing: Theme.stackSpacing) {
              Button { finish(true) } label: { Text(m.L.t("Salvar no Saúde")) }
                .freyaButton()
              Button { confirm = true } label: { Text(m.L.t("Não salvar")) }
                .freyaButton(.destructive)
            }
            .padding(.top, 6)
            .disabled(busy)
          }
        }
      }
      .navigationTitle(m.L.t("Resumo"))
      .navigationBarBackButtonHidden(true)
      .confirmationDialog(m.L.t("Não salvar"), isPresented: $confirm, titleVisibility: .visible) {
        Button(m.L.t("Não salvar"), role: .destructive) { finish(false) }
        Button(m.L.t("Cancelar"), role: .cancel) {}
      } message: {
        Text(m.L.t("As séries registradas são mantidas."))
      }
    }
  }

  private func finish(_ save: Bool) {
    busy = true
    Task { await m.finish(saveToHealth: save); busy = false }
  }
}
