#if MODULE_MASCOT
import Foundation
import Testing

@testable import {{TEST_HOST_NAME}}

/// The mascot's mood follows the task. A compile error covers a phase with no mood; these cover
/// the wrong mood.
struct MascotTests {
    @Test func theMascotIsSorryOnlyWhenTheWorkFailed() {
        #expect(TaskPhase.failed.mood == .sorry)
        #expect(TaskPhase.idle.mood == .resting)
        #expect(TaskPhase.working.mood == .working)
    }

    @Test func noPhaseLooksPleasedBecausePleasedFollowsAResult() {
        for phase in [TaskPhase.idle, .working, .failed] {
            #expect(phase.mood != .pleased)
        }
    }
}
#endif
