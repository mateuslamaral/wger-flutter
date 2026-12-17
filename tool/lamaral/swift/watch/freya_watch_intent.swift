import AppIntents

/// "Iniciar treino de hoje no relógio" (watch plan v5 §4, stage 2): the iPhone Shortcuts arrival automation's action.
/// Pure Swift, no Dart, no parameters and no returned value (security review W-F7); results are fixed texts with no
/// exercise, set or weight data (R2-15). The watch app's handle(_ workoutConfiguration:) starts today's session; a
/// session already running there is left unchanged.
@available(iOS 26.0, *)
struct IniciarTreinoNoRelogioIntent: AppIntent {
  static let title: LocalizedStringResource = "Iniciar treino de hoje no relógio"
  static let description = IntentDescription("Abre a Freya no Apple Watch e começa o treino de hoje.")
  static let supportedModes: IntentModes = [.background, .foreground(.dynamic)]

  @MainActor
  func perform() async throws -> some IntentResult & ProvidesDialog {
    var outcome = await Self.start()
    if outcome == "unavailable", systemContext.currentMode.canContinueInForeground {
      // R2-16: a background start can fail on a locked phone; retry once from the foreground. A declined unlock or
      // a cancel must still end in one of the fixed texts (W-F7), never the system's error.
      do {
        try await continueInForeground(nil, alwaysConfirm: false)
        outcome = await Self.start()
      } catch {
        outcome = "unavailable"
      }
    }
    return .result(dialog: IntentDialog(Self.text(for: outcome)))
  }

  static func text(for outcome: String) -> LocalizedStringResource {
    switch outcome {
    case "started": return "Treino iniciado no relógio"
    case "notInstalled": return "Freya não está instalada no relógio"
    default: return "Relógio indisponível"
    }
  }

  @MainActor
  static func start() async -> String {
    FreyaWatchBridge.shared.activate()
    return await withCheckedContinuation { c in FreyaWatchBridge.shared.startWatchApp { c.resume(returning: $0) } }
  }
}
