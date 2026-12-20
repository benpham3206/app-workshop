#if MODULE_MASCOT
import Foundation
import Testing

@testable import {{TEST_HOST_NAME}}

/// Dew answers a touch and then settles, so it stops asking for frames. This goes with `Shared/MascotPlay.swift`.
struct MascotPlayTests {
    @Test func aBoopMakesDewHappyAndThenItSettles() {
        var dew = Dew()
        dew.tap(at: SIMD2<Double>(14, -6))
        #expect(dew.face(for: .resting) == .pleased)

        dew.advance(by: 0.10)
        #expect(dew.squash != 0)
        #expect(dew.position.y < 0)

        dew.advance(by: 3)
        #expect(dew.face(for: .resting) == .resting)
        #expect(dew.position == .zero)
        #expect(dew.motion == .idle)
        #expect(dew.nextWake != nil)
    }
}
#endif
