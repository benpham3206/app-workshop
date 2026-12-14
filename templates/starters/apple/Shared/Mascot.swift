import SwiftUI

/// How the mascot looks. Each one is a picture in `MascotArt`.
enum MascotMood: CaseIterable {
    /// Nothing is happening. The mascot waits with the person.
    case resting
    /// The work is running.
    case working
    /// A result just arrived.
    case pleased
    /// The work failed. The mascot is sorry, and never blames the person.
    case sorry
}

extension TaskPhase {
    /// The mood for each phase. There is no `default`, so a new phase does not compile until
    /// someone decides how the mascot looks in it.
    var mood: MascotMood {
        switch self {
        case .idle: .resting
        case .working: .working
        case .failed: .sorry
        }
    }
}

/// The mascot beside a task. Its mood follows the task's phase, and it is pleased for a moment
/// after each result.
///
/// It stands where the app has nothing else to show: the empty list and the empty detail. It is
/// never in the way of the task, and VoiceOver skips it, because the text beside it already says
/// what happened.
struct TaskMascot: View {
    let task: FirstTask
    @State private var isPleased = false
    @State private var celebration: Task<Void, Never>?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ScaledMetric(relativeTo: .largeTitle) private var size = 72.0

    var body: some View {
        let mood = isPleased ? MascotMood.pleased : task.phase.mood
        MascotArt(mood: mood)
            .frame(width: size, height: size)
            // The mood changes with a short move. With Reduce Motion on, the picture changes in place.
            .animation(reduceMotion ? nil : .smooth(duration: 0.3), value: mood)
            .accessibilityHidden(true)
            .onChange(of: task.finished) {
                celebration?.cancel()
                celebration = Task {
                    isPleased = true
                    try? await Task.sleep(for: .seconds(2))
                    if !Task.isCancelled { isPleased = false }
                }
            }
    }
}
