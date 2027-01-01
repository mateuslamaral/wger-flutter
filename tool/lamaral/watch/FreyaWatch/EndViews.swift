// End flow (plan v5 change #1; board 7, 8): `Encerrar o treino?` → summary with `Salvar no Saúde` / `Não salvar`
// (destructive, confirmed) and the fixed line `As séries registradas são mantidas.` (W-D12). A workout followed from
// the iPhone shows the summary without the two buttons: ended on either device, it saves by itself.
import SwiftUI

struct EndConfirmView: View {
  @EnvironmentObject private var m: AppModel
  var body: some View {
    if let s = m.shown {
      let c = SessionEngine.counts(s)
      // A question: centered (C); "Voltar" first, "Encerrar" last and outlined, it loses something (F).
      ScrollView {
        VStack(spacing: Theme.stackSpacing) {
          Text(m.L.t("Encerrar o treino?")).font(.title3.bold()).lineLimit(2).minimumScaleFactor(0.8)
          Text(SessionEngine.countText(done: c.done, total: c.total, logged: true, m.L))
            .font(.footnote)
            .foregroundStyle(Theme.secondary)
          Button { m.backToWorkout() } label: { Text(m.L.t("Voltar")) }
            .freyaButton()
            .padding(.top, 4)
          Button { m.endWorkout() } label: { Text(m.L.t("Encerrar")) }
            .freyaButton(.destructive)
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
      }
      .freyaMargins()
      .navigationBarBackButtonHidden(true)
    }
  }
}

struct SummaryView: View {
  @EnvironmentObject private var m: AppModel

  var body: some View {
    if let s = m.shown {
      let c = SessionEngine.counts(s)
      let minutes = Int((SessionEngine.elapsed(s, now: m.now) / 60).rounded())
      let stats = [m.L.t("%lld min", minutes)] + (m.averageHeartRate.map { [m.L.t("%lld bpm méd.", Int($0.rounded()))] } ?? [])
      ScrollView {
        VStack(alignment: .leading, spacing: 4) {
          Text(SessionEngine.countText(done: c.done, total: c.total, logged: false, m.L)).font(.title3.bold())
          Text(stats.joined(separator: " · ")).font(.footnote).foregroundStyle(Theme.secondary)
          // Encerrar saved it at once, on either device (step 5 plan): it leaves once saved; a failure shows "O Saúde
          // não salvou o treino". Nothing to answer here.
          Text(m.L.t("Salvando no Saúde…"))
            .font(.footnote)
            .foregroundStyle(Theme.secondary)
            .fixedSize(horizontal: false, vertical: true)
        }
        // At the margin, not a narrow block the scroll view centers (B).
        .frame(maxWidth: .infinity, alignment: .leading)
      }
      .freyaMargins()
      .navigationTitle(m.L.t("Resumo"))
      .navigationBarBackButtonHidden(true)
    }
  }
}
