// Ultra Action button (plan v5 §4, security review W-F7): a watch-target `StartWorkoutIntent` with one static style,
// `hoje` "Treino de hoje". No per-routine-day entities or names reach the system (Shortcuts, suggestions), no other
// parameters, a fixed result. Starting while a Freya session runs is a no-op that only brings the app forward.
import AppIntents

enum FreyaWorkoutStyle: String, AppEnum {
  case hoje

  static let typeDisplayRepresentation = TypeDisplayRepresentation(name: LocalizedStringResource("Treino"))
  static let caseDisplayRepresentations: [FreyaWorkoutStyle: DisplayRepresentation] = [
    .hoje: DisplayRepresentation(title: LocalizedStringResource("Treino de hoje")),
  ]
}

struct FreyaStartWorkoutIntent: StartWorkoutIntent {
  static let title = LocalizedStringResource("Iniciar treino")
  static var suggestedWorkouts: [FreyaStartWorkoutIntent] { [FreyaStartWorkoutIntent()] }

  @Parameter(title: LocalizedStringResource("Treino"))
  var workoutStyle: FreyaWorkoutStyle

  init() { workoutStyle = .hoje }

  var displayRepresentation: DisplayRepresentation {
    FreyaWorkoutStyle.caseDisplayRepresentations[workoutStyle] ?? DisplayRepresentation(title: "Freya")
  }

  @MainActor
  func perform() async throws -> some IntentResult {
    AppModel.shared.startFromIntent()
    return .result()
  }
}
