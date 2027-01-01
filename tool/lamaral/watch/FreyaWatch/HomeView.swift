// Hoje (plan §2.1.1, §2.1.3–4; board 1, 15, 16, 18, 19, 20): today's day, week count, exercises, Iniciar treino,
// Outro treino (toolbar), sync line, stale footer, HR hint, rest day, first use, logged out, owner mismatch.
import SwiftUI

struct HomeView: View {
  @EnvironmentObject private var m: AppModel

  var body: some View {
    if m.acompanharOffer {
      AcompanharView()
    } else {
      today
    }
  }

  @ViewBuilder private var today: some View {
    switch m.homeState {
    case .training(let day):
      DayView(day: day, title: m.L.t("Hoje"), heading: "\(day.name) · \(m.weekdayToday())", showOther: true)
    case .restDay(let next):
      RestDayView(next: next)
    case .firstUse:
      MessageView(icon: "heart.text.square.fill", title: m.L.t("Abra a Freya no iPhone para começar"), detail: nil)
    case .loggedOut:
      MessageView(icon: "person.crop.circle", title: m.L.t("Entre na Freya no iPhone"), detail: nil)
    case .notOptedIn:
      MessageView(icon: "applewatch", title: m.L.t("Ative o relógio na Freya do iPhone"),
                  detail: m.L.t("Configurações › Usar o Apple Watch"))
        .accessibilityElement(children: .combine)
    case .ownerMismatch(let name):
      MessageView(icon: "person.crop.circle.badge.exclamationmark", title: m.L.t("Esta rotina é de outra conta."),
                  detail: m.L.t("Entre como %@ no iPhone.", name))
        .accessibilityElement(children: .combine)
    }
  }
}

/// A training day with Iniciar treino: Hoje, and each day under Outro treino.
struct DayView: View {
  @EnvironmentObject private var m: AppModel
  let day: Day
  let title: String
  let heading: String
  var showOther = false

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 6) {
        Text(heading)
          .font(.title3.bold())
          .lineLimit(2)
          .minimumScaleFactor(0.8)
        if let stale = m.staleFooter {
          Label(stale, systemImage: "clock.arrow.circlepath")
            .font(.footnote)
            .foregroundStyle(Theme.secondary)
        }
        if let w = m.week {
          Text(m.L.t("%lld/%lld treinos esta semana", w.done, w.target))
            .font(.footnote)
            .foregroundStyle(Theme.secondary)
        }
        if m.hrDenied { HeartRateHint() }
        let names = Home.exerciseNames(day)
        VStack(alignment: .leading, spacing: 3) {
          ForEach(names.prefix(3), id: \.self) { name in
            HStack(spacing: 6) {
              Circle().fill(Theme.crimson).frame(width: 6, height: 6).accessibilityHidden(true)
              Text(name).font(.body).lineLimit(1)
            }
          }
          if names.count > 3 {
            Text(m.L.t("+%lld exercícios", names.count - 3))
              .font(.footnote)
              .foregroundStyle(Theme.secondary)
              .padding(.leading, 12)
          }
        }
        Button {
          m.start(dayId: day.dayId)
        } label: {
          IconLabel(systemImage: "play.fill", spoken: m.L.t("Começar"))
        }
        .freyaButton()
        .padding(.top, 4)
        if let line = m.syncLine {
          Text(line)
            .font(.footnote)
            .foregroundStyle(Theme.secondary)
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
        }
      }
      .frame(maxWidth: .infinity, alignment: .leading)
    }
    .freyaMargins()
    .navigationTitle(title)
    .toolbar {
      if showOther {
        ToolbarItem(placement: .topBarLeading) {
          NavigationLink {
            DayListView()
          } label: {
            Image(systemName: "arrow.left.arrow.right").foregroundStyle(.white)
          }
          .tint(Theme.fill)
          .accessibilityLabel(m.L.t("Outro treino"))
        }
      }
    }
  }
}

struct HeartRateHint: View {
  @EnvironmentObject private var m: AppModel
  var body: some View {
    VStack(alignment: .leading, spacing: 4) {
      HStack(alignment: .top, spacing: 6) {
        Image(systemName: "heart.slash")
          .foregroundStyle(Theme.crimsonText)
          .accessibilityHidden(true)
        Text(m.L.t("Permita a frequência cardíaca no app Saúde"))
          .font(.footnote)
          .fixedSize(horizontal: false, vertical: true)
      }
      .padding(8)
      .frame(maxWidth: .infinity, alignment: .leading)
      .background(RoundedRectangle(cornerRadius: 12).fill(Theme.fill))
      Text(m.L.t("Na sessão: — bpm"))
        .font(.footnote)
        .foregroundStyle(Theme.secondary)
    }
  }
}

/// Outro treino: every training day of the routine copy.
struct DayListView: View {
  @EnvironmentObject private var m: AppModel
  var body: some View {
    List {
      ForEach(m.data.copy.map(Home.otherDays) ?? [], id: \.dayId) { day in
        NavigationLink {
          DayView(day: day, title: m.L.t("Outro treino"), heading: day.name)
        } label: {
          VStack(alignment: .leading, spacing: 2) {
            Text(day.name).font(.headline)
            Text(Home.exerciseNames(day).prefix(2).joined(separator: ", "))
              .font(.footnote)
              .foregroundStyle(Theme.secondary)
              .lineLimit(1)
          }
        }
      }
    }
    .navigationTitle(m.L.t("Outro treino"))
  }
}

struct RestDayView: View {
  @EnvironmentObject private var m: AppModel
  let next: Day7?

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 6) {
        Label(m.L.t("Descanso"), systemImage: "moon.fill").font(.title3.bold())
        if let next, let name = next.dayName {
          let wd = Home.weekday(day: next.date, m.L).map { " · \($0)" } ?? ""
          Text(m.L.t("Próximo: %@", name + wd))
            .font(.footnote)
            .foregroundStyle(Theme.secondary)
        }
        if let stale = m.staleFooter {
          Label(stale, systemImage: "clock.arrow.circlepath").font(.footnote).foregroundStyle(Theme.secondary)
        }
        if m.hrDenied { HeartRateHint() }
        NavigationLink {
          DayListView()
        } label: {
          Label(m.L.t("Outro treino"), systemImage: "arrow.left.arrow.right")
        }
        .freyaButton(.secondary)
        .padding(.top, 12)
        if let line = m.syncLine {
          Text(line)
            .font(.footnote)
            .foregroundStyle(Theme.secondary)
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
        }
      }
      .frame(maxWidth: .infinity, alignment: .leading)
    }
    .freyaMargins()
    .navigationTitle(m.L.t("Hoje"))
  }
}

struct MessageView: View {
  let icon: String
  let title: String
  let detail: String?

  var body: some View {
    ScrollView {
      VStack(spacing: 8) {
        Image(systemName: icon)
          .font(.system(size: 40))
          .foregroundStyle(Theme.crimsonText)
          .accessibilityHidden(true)
          .padding(.top, 8)
        Text(title)
          .font(.headline)
          .multilineTextAlignment(.center)
          .fixedSize(horizontal: false, vertical: true)
        if let detail {
          Text(detail)
            .font(.body)
            .foregroundStyle(Theme.secondary)
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
        }
      }
      .frame(maxWidth: .infinity)
    }
    .freyaMargins()
    .navigationTitle("Freya")
  }
}
