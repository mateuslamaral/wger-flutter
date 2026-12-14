/// Freya whole-workout Live Activity attributes (plan §5.1). Compiled into Runner and the widget extension.
@available(iOS 16.2, *)
struct FreyaWorkoutAttributes: ActivityAttributes {
  typealias ContentState = FreyaWorkoutContentState
  typealias Phase = FreyaWorkoutPhase

  var routineId: Int
  var dayId: Int
  var iteration: Int
  /// "r12:d34:i2" (no validUntil: stable across open → restore → start).
  var sessionKey: String
  /// "wger://freya/gym/12/34/2", built in Dart by G's freyaUri (one source for the URL format).
  var deepLink: String?

  init(_ s: FreyaWorkoutStatic) {
    routineId = s.routineId
    dayId = s.dayId
    iteration = s.iteration
    sessionKey = s.sessionKey
    deepLink = s.deepLink
  }

  var asStatic: FreyaWorkoutStatic {
    FreyaWorkoutStatic(
      routineId: routineId, dayId: dayId, iteration: iteration, sessionKey: sessionKey,
      deepLink: deepLink)
  }
}
