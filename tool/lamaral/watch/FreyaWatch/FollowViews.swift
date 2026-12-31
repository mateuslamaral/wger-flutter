// Follow mode screens (step 4, tool/lamaral/watch/FOLLOW-PLAN.md revision 3): the led start's wait, the 20 min
// prompt and Hoje's Acompanhar. The set screens themselves are SessionView's, fed by `AppModel.shown`.
import SwiftUI

/// "Aguardando o iPhone…": a led start runs HealthKit and waits for the phone's first `live`. From 30 s it offers
/// "Treinar só no relógio" (only by a tap, never by itself); at 3 min AppModel ends the session unsaved.
struct FollowWaitView: View {
  @EnvironmentObject private var m: AppModel

  var body: some View {
    TimelineView(.periodic(from: .now, by: 1)) { _ in
      ScrollView {
        VStack(alignment: .leading, spacing: Theme.stackSpacing) {
          ProgressView()
          Text(m.L.t("Aguardando o iPhone…")).font(.title3.bold())
          if m.followWaitScreen == .offerAlone {
            Button { m.trainAlone() } label: { Text(m.L.t("Treinar só no relógio")) }
              .freyaButton()
          }
          Button { m.stopWaitingForPhone() } label: { Text(m.L.t("Voltar")) }
            .freyaButton(.secondary)
        }
      }
    }
    .navigationBarBackButtonHidden(true)
  }
}

/// 20 min without the phone (and its `status` unanswered): "Treino no iPhone terminou?".
struct FollowPromptView: View {
  @EnvironmentObject private var m: AppModel

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: Theme.stackSpacing) {
        Text(m.L.t("Treino no iPhone terminou?")).font(.title3.bold())
        Button { m.answerPrompt(save: true) } label: { Text(m.L.t("Salvar")) }
          .freyaButton()
        Button(role: .destructive) { m.answerPrompt(save: false) } label: { Text(m.L.t("Descartar")) }
          .freyaButton(.secondary)
        Button { m.answerPrompt(save: nil) } label: { Text(m.L.t("Continuar")) }
          .freyaButton(.secondary)
      }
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
    }
    .navigationTitle(m.L.t("Hoje"))
  }
}

/// A Health save failed (an end, or a switch's old part): the workout is kept. Tentar de novo / Não salvar.
struct HealthFailedView: View {
  @EnvironmentObject private var m: AppModel

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: Theme.stackSpacing) {
        Text(m.L.t("O Saúde não salvou o treino.")).font(.title3.bold())
        Text(m.L.t("As séries registradas são mantidas.")).font(.footnote).foregroundStyle(Theme.secondary)
        Button { m.answerHealthFailed(retry: true) } label: { Text(m.L.t("Tentar de novo")) }
          .freyaButton()
        Button(role: .destructive) { m.answerHealthFailed(retry: false) } label: { Text(m.L.t("Não salvar")) }
          .freyaButton(.secondary)
      }
    }
    .navigationBarBackButtonHidden(true)
  }
}

/// Health permission is off: the workout was not saved to Health. Said once.
struct HealthDeniedView: View {
  @EnvironmentObject private var m: AppModel

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: Theme.stackSpacing) {
        Text(m.L.t("Sem permissão do Saúde")).font(.title3.bold())
        Text(m.L.t("O treino não foi salvo no Saúde.")).font(.footnote).foregroundStyle(Theme.secondary)
        Button { m.dismissHealthDenied() } label: { Text(m.L.t("OK")) }
          .freyaButton()
      }
    }
    .navigationBarBackButtonHidden(true)
  }
}
