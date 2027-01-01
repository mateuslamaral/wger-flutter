// Follow mode screens (step 4, tool/lamaral/watch/FOLLOW-PLAN.md revision 3): the led start's wait and Hoje's
// Acompanhar. The set screens themselves are SessionView's, fed by `AppModel.shown`.
import SwiftUI

/// "Aguardando o iPhone…": a led start runs HealthKit and waits for the phone's first `live`. From 30 s it offers
/// "Só no relógio" (only by a tap, never by itself); at 3 min AppModel ends the session unsaved.
struct FollowWaitView: View {
  @EnvironmentObject private var m: AppModel

  var body: some View {
    TimelineView(.periodic(from: .now, by: 1)) { _ in
      // One message: centered, the spinner as its icon (C).
      ScrollView {
        VStack(spacing: Theme.stackSpacing) {
          ProgressView()
          Text(m.L.t("Aguardando o iPhone…")).font(.title3.bold()).multilineTextAlignment(.center)
          if m.followWaitScreen == .offerAlone {
            Button { m.trainAlone() } label: { Text(m.L.t("Só no relógio")) }
              .freyaButton()
          }
          Button { m.stopWaitingForPhone() } label: { Text(m.L.t("Voltar")) }
            .freyaButton(.secondary)
        }
        .frame(maxWidth: .infinity)
      }
      .freyaMargins()
    }
    .navigationBarBackButtonHidden(true)
  }
}

/// Hoje while the phone's gym mode runs and nothing runs here: "Treino no iPhone · Acompanhar".
struct AcompanharView: View {
  @EnvironmentObject private var m: AppModel

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: Theme.stackSpacing) {
        Text(m.L.t("Treino no iPhone")).font(.title3.bold())
        Button { m.acompanhar() } label: { Label(m.L.t("Acompanhar"), systemImage: "iphone") }
          .freyaButton()
      }
      .frame(maxWidth: .infinity, alignment: .leading)
    }
    .freyaMargins()
    .navigationTitle(m.L.t("Hoje"))
  }
}

/// A Health save failed (an end, or a switch's old part): the workout is kept. Tentar de novo / Não salvar.
struct HealthFailedView: View {
  @EnvironmentObject private var m: AppModel

  var body: some View {
    // Centered without an icon (C): one would push "Não salvar" further off a 42 mm screen. "Não salvar" loses
    // something: outlined in crimson (A).
    ScrollView {
      VStack(spacing: Theme.stackSpacing) {
        // Two lines at most: the narrower margin (B) would give it a third at the largest text and push "Tentar de
        // novo" off a 42 mm screen; it shrinks a little instead.
        Text(m.L.t("O Saúde não salvou o treino.")).font(.title3.bold()).lineLimit(2).minimumScaleFactor(0.8)
        Text(m.L.t("As séries registradas são mantidas.")).font(.footnote).foregroundStyle(Theme.secondary)
        Button { m.answerHealthFailed(retry: true) } label: { Text(m.L.t("Tentar de novo")) }
          .freyaButton()
        Button(role: .destructive) { m.answerHealthFailed(retry: false) } label: { Text(m.L.t("Não salvar")) }
          .freyaButton(.destructive)
      }
      .multilineTextAlignment(.center)
      .frame(maxWidth: .infinity)
    }
    .freyaMargins()
    .navigationBarBackButtonHidden(true)
  }
}

/// Health permission is off: the workout was not saved to Health. Said once.
struct HealthDeniedView: View {
  @EnvironmentObject private var m: AppModel

  var body: some View {
    // Centered without an icon, as the other Health screen (C).
    ScrollView {
      VStack(spacing: Theme.stackSpacing) {
        Text(m.L.t("Sem permissão do Saúde")).font(.title3.bold())
        Text(m.L.t("O treino não foi salvo no Saúde.")).font(.footnote).foregroundStyle(Theme.secondary)
        Button { m.dismissHealthDenied() } label: { Text(m.L.t("OK")) }
          .freyaButton()
      }
      .multilineTextAlignment(.center)
      .frame(maxWidth: .infinity)
    }
    .freyaMargins()
    .navigationBarBackButtonHidden(true)
  }
}
