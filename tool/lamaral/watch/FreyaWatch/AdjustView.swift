// Ajustar (W-D13, board 3): its own pushed screen outside the paged TabView. Tap a field to focus it; the Digital
// Crown edits the focused field in detents with haptics (bounds/steps from FreyaWatchCore.Crown); each field has
// an accessibilityAdjustableAction. `Meta …` underneath; Registrar logs and returns.
import SwiftUI

struct AdjustView: View {
  @EnvironmentObject private var m: AppModel
  @Environment(\.dismiss) private var dismiss
  let index: Int
  @State private var values = SetValues()
  @State private var loaded = false
  @FocusState private var focus: FieldKind?
  @Environment(\.isLuminanceReduced) private var systemDim
  /// Always-On (§7.2): no exercise name, no weights wrist-down: only timer, the set count `n/N` (read aloud as
  /// `Série n de N`) and HR.
  private var dim: Bool { systemDim || m.debugDim }

  var body: some View {
    if let s = m.shown {
      let p = s.pages[index]
      let fields = Crown.fields(p, s.units, plateStep: s.plateStep)
      let pos = SessionEngine.position(s, index)
      if dim {
        VStack(alignment: .leading, spacing: 4) {
          SessionHeaderRow(s: s, elapsed: false)
          if let pos {
            Text(WatchLook.count(pos.n, of: pos.of)).font(.body)
              .accessibilityLabel(m.L.t("Série %lld de %lld", pos.n, pos.of))
          }
          SessionHeader.elapsedText(m, s)
            .font(.system(size: 40, weight: .bold, design: .rounded))
            .foregroundStyle(.white.opacity(Theme.dimOpacity))
          Text(m.L.t("Tempo de treino")).font(.footnote).foregroundStyle(Theme.secondary.opacity(Theme.dimOpacity))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, Theme.margin)
        .navigationTitle(m.L.t("Ajustar"))
      } else {
      ScrollView {
        VStack(alignment: .leading, spacing: 6) {
          Text([p.exerciseName, pos.map { WatchLook.count($0.n, of: $0.of) }].compactMap { $0 }.joined(separator: " · "))
            .font(.footnote)
            .foregroundStyle(Theme.secondary)
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            // Shown as "name · 3/4"; read aloud with the words, as everywhere else ("Série 3 de 4" / "Set 3 of 4").
            .accessibilityLabel([p.exerciseName, pos.map { m.L.t("Série %lld de %lld", $0.n, $0.of) }]
              .compactMap { $0 }.joined(separator: ", "))
          ForEach(fields, id: \.kind) { f in
            FieldRow(spec: f, value: binding(f.kind), unit: unitSymbol(f, p, s), focused: focus == f.kind, L: m.L)
              .focusable(true)
              .focused($focus, equals: f.kind)
              .digitalCrownRotation(crownBinding(f), from: f.min, through: f.max, by: f.step, sensitivity: .low,
                                    isContinuous: false, isHapticFeedbackEnabled: true)
              .onTapGesture { focus = f.kind }
          }
          Text(m.L.t("Meta %@", SetFormat.planned(p, s.units, m.L)))
            .font(.footnote)
            .foregroundStyle(Theme.secondary)
            .frame(maxWidth: .infinity)
          Button {
            m.select(index)
            m.log(values)
            m.adjustingIndex = nil
            dismiss()
          } label: {
            IconLabel(systemImage: "checkmark", spoken: m.L.t("Registrar"))
          }
          .freyaButton()
          .padding(.top, 2)
        }
      }
      .freyaMargins()
      .navigationTitle(m.L.t("Ajustar"))
      .onAppear {
        guard !loaded else { return }
        values = SessionEngine.draft(s, at: index)
        loaded = true
        focus = fields.first?.kind
        m.followAdjustOpened(index)
      }
      // Following: each change goes to the phone (throttled), and a phone change of this set shows here at once.
      .onChange(of: values) { _, v in
        if loaded, m.isFollowShown, v != SessionEngine.draft(s, at: index) { m.followEdit(v) }
      }
      .onChange(of: m.followPhoneVersion) { _, _ in
        if let now = m.shown { values = SessionEngine.draft(now, at: index) }
      }
      }
    }
  }

  private func binding(_ k: FieldKind) -> Binding<Double?> {
    Binding(get: {
      switch k { case .reps: return values.reps; case .weight: return values.weight; case .rir: return values.rir }
    }, set: { v in
      switch k { case .reps: values.reps = v; case .weight: values.weight = v; case .rir: values.rir = v }
    })
  }

  private func crownBinding(_ f: FieldSpec) -> Binding<Double> {
    let b = binding(f.kind)
    return Binding(get: { b.wrappedValue ?? f.min }, set: { b.wrappedValue = f.snap($0) })
  }

  private func unitSymbol(_ f: FieldSpec, _ p: Page, _ s: SessionState) -> String? {
    let u = s.units.pair(for: p)
    switch f.kind {
    case .reps: return u.reps.symbol
    case .weight: return u.weight.isSpeed ? (u.weight == .kmh ? "km/h" : "mph") : nil
    case .rir: return nil
    }
  }
}

struct FieldRow: View {
  let spec: FieldSpec
  @Binding var value: Double?
  let unit: String?
  let focused: Bool
  let L: Localizer

  var valueText: String {
    guard let v = value else { return "—" }
    return [L.num(v), unit].compactMap { $0 }.joined(separator: " ")
  }

  var body: some View {
    HStack(spacing: 4) {
      Text(L.t(spec.label))
        .font(.footnote)
        .foregroundStyle(Theme.secondary)
        .lineLimit(1)
        .minimumScaleFactor(0.8)
      Spacer(minLength: 2)
      if focused {
        Image(systemName: "chevron.up.chevron.down")
          .font(.footnote)
          .foregroundStyle(Theme.crimsonText)
          .accessibilityHidden(true)
      }
      Text(valueText)
        .font(.system(size: 24, weight: .bold, design: .rounded))
        .monospacedDigit()
        .lineLimit(1)
        .minimumScaleFactor(0.6)
    }
    .padding(.horizontal, 10)
    .frame(minHeight: 44)
    .background(RoundedRectangle(cornerRadius: 12).fill(Theme.fill))
    .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(focused ? Theme.crimsonText : Theme.outline,
                                                             lineWidth: focused ? 2 : 1))
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(L.t(spec.label))
    .accessibilityValue(valueText)
    .accessibilityAdjustableAction { dir in
      switch dir {
      case .increment: value = spec.adjust(value, detents: 1)
      case .decrement: value = spec.adjust(value, detents: -1)
      @unknown default: break
      }
    }
  }
}
