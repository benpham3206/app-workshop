import Foundation

// The runner for the voice session: it runs each scenario in `AppTests/VoiceScripts.swift` and prints one line for it.
// `tests/generation/test_voice_session.py` compiles it with the session and the scripts, and reads the lines.

var failed = 0
for scenario in VoiceScenarios.all {
    let problems = await scenario.run()
    if problems.isEmpty {
        print("ok \(scenario.name)")
    } else {
        failed += 1
        print("FAIL \(scenario.name): \(problems.joined(separator: "; "))")
    }
}
exit(failed == 0 ? 0 : 1)
