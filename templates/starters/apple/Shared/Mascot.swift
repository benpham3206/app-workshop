#if MODULE_MASCOT
import SwiftUI

/// How the mascot looks. The character draws one picture for each.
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

/// The key for the one mascot setting. A person who does not want a character on screen turns it
/// off in the app's settings, and the empty screens show a plain symbol.
enum MascotSetting {
    static let key = Store.Key.mascotShown
}

/// The picture in an empty screen: the mascot, or the symbol when the person turned the mascot off.
struct TaskPicture: View {
    let task: FirstTask
    let symbol: String
    @AppStorage(MascotSetting.key) private var showsMascot = true

    var body: some View {
        if showsMascot {
            TaskMascot(task: task)
        } else {
            // The title beside it says what is missing. VoiceOver would read this symbol as "Inbox".
            Image(systemName: symbol)
                .accessibilityHidden(true)
        }
    }
}

/// The mascot's switch, in the settings sheet on iPhone and iPad and in Settings on Mac.
struct MascotSection: View {
    @AppStorage(MascotSetting.key) private var showsMascot = true

    var body: some View {
        Section {
            Toggle("Show \(MascotCharacter.name)", isOn: $showsMascot)
        } footer: {
            Text("\(MascotCharacter.name) is the character on the empty screens.")
        }
    }
}

/// The mascot beside a task. Its mood follows the task's phase, and it is pleased for a moment
/// after each result.
///
/// It stands where the app has nothing else to show: the empty list and the empty detail. It is
/// never in the way of the task, and VoiceOver skips it, because the text beside it already says
/// what happened.
///
/// `MascotCharacter` draws the mood and gives the character's name. The starter's is Dew, in
/// `MascotPlay.swift`. Your own character is a view with that name that takes a mood.
struct TaskMascot: View {
    let task: FirstTask
    @State private var isPleased = false
    @State private var celebration: Task<Void, Never>?

    private var mood: MascotMood {
        let phaseMood = task.phase.mood
        return isPleased && phaseMood == .resting ? .pleased : phaseMood
    }

    var body: some View {
        MascotCharacter(mood: mood)
            .accessibilityHidden(true)
            .onChange(of: task.finished) {
                celebration?.cancel()
                isPleased = true
                celebration = Task {
                    try? await Task.sleep(for: .seconds(2))
                    if !Task.isCancelled { isPleased = false }
                }
            }
            .onDisappear {
                celebration?.cancel()
                isPleased = false
            }
    }
}
#endif
