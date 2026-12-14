import Testing
@testable import {{TEST_HOST_NAME}}
import Foundation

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

    @Test func aBoopMakesDewHappyAndThenItSettles() {
        var dew = Dew()
        let touch = SIMD2<Double>(14, -6)
        dew.tap(at: touch)
        #expect(dew.face(for: .resting) == .pleased)
        #expect(dew.caption?.text == "boop received.")
        #expect(dew.ripples.first?.origin == touch / 34)

        dew.advance(by: 0.10)
        #expect(dew.squash != 0)
        #expect(dew.position.y < 0)

        dew.advance(by: 3)
        #expect(dew.face(for: .resting) == .resting)
        #expect(dew.position == .zero)
        #expect(dew.motion == .idle)
        #expect(dew.nextWake != nil)
    }

    @Test func everyFifthBoopIsLove() {
        var dew = Dew()
        for count in 1...10 {
            dew.tap(at: .zero)
            #expect(dew.playMood == (count.isMultiple(of: 5) ? .love : .happy))
            dew.advance(by: 0.5)
        }
    }

    @Test func aSlowReleaseBouncesAndComesHome() {
        var dew = liftedDew()
        let release = SIMD2<Double>(42, -58)
        dew.release(at: release, velocity: SIMD2<Double>(60, 55))
        #expect(dew.velocity == SIMD2<Double>(60, 55))

        var bounced = false
        for _ in 0..<90 {
            dew.advance(by: 1.0 / 120)
            bounced = bounced || dew.velocity.y < 0
        }
        #expect(bounced)
        #expect(dew.droplets.isEmpty)

        dew.advance(by: 4)
        #expect(dew.motion == .idle)
        #expect(dew.position == .zero)
    }

    @Test func aHardThrowSplashesAndRegathersAtHome() {
        var dew = liftedDew()
        dew.release(at: SIMD2<Double>(42, -58), velocity: SIMD2<Double>(100, 690))
        dew.advance(by: 0.25)
        #expect(dew.motion == .splash)
        #expect(dew.droplets.count == 18)
        #expect(dew.form == 0)

        dew.advance(by: 5)
        #expect(dew.motion == .idle)
        #expect(dew.position == .zero)
        #expect(dew.droplets.isEmpty)
        #expect(dew.form == 1)
    }

    @Test func aDoubleTapTogglesFrostAndIceDoesNotSplash() {
        var dew = Dew()
        doubleTap(&dew)
        #expect(dew.isFrosted)
        dew.advance(by: 2)
        #expect(dew.frost > 0.85)

        lift(&dew)
        dew.release(at: SIMD2<Double>(42, -58), velocity: SIMD2<Double>(100, 690))
        var bounced = false
        for _ in 0..<70 {
            dew.advance(by: 1.0 / 120)
            #expect(dew.droplets.isEmpty)
            bounced = bounced || dew.velocity.y < 0
        }
        #expect(bounced)

        dew.advance(by: 3)
        doubleTap(&dew)
        #expect(!dew.isFrosted)
        dew.advance(by: 3.5)
        #expect(dew.frost == 0)
    }

    @Test func dewSleepsAfterTwentyFiveSecondsAndWakesOnTouch() {
        var dew = Dew()
        dew.advance(by: 24.9)
        #expect(dew.motion == .idle)
        dew.advance(by: 0.2)
        #expect(dew.motion == .sleep)
        dew.advance(by: 3.5)
        #expect(dew.frost == 1)
        #expect(!dew.needsFrames)

        dew.press(at: .zero)
        #expect(dew.motion == .idle)
        #expect(dew.face(for: .resting) == .pleased)
        let wakeLine = dew.caption?.text
        #expect(wakeLine != nil)
        dew.release(at: .zero, velocity: .zero)
        #expect(dew.caption?.text == wakeLine)
        dew.advance(by: 4)
        #expect(dew.frost == 0)
    }

    @Test func reduceMotionChangesTheFaceAndMovesNothing() {
        var dew = Dew()
        dew.setReduceMotion(true)
        dew.tap(at: SIMD2<Double>(8, -3))
        dew.advance(by: 0.14)
        #expect(dew.face(for: .resting) == .pleased)
        #expect(dew.captionOpacity == 1)
        #expect(dew.position == .zero)
        #expect(dew.velocity == .zero)
        #expect(dew.squash == 0)
        #expect(dew.stretch == 0)
        #expect(dew.ripples.isEmpty)

        lift(&dew)
        dew.release(at: SIMD2<Double>(42, -58), velocity: SIMD2<Double>(100, 690))
        dew.advance(by: 1)
        #expect(dew.position == .zero)
        #expect(dew.droplets.isEmpty)
    }

    @Test func workingAndSorryWinOverBoopsAndDrags() {
        var dew = Dew()
        dew.tap(at: .zero)
        #expect(dew.face(for: .working) == .working)
        #expect(dew.face(for: .sorry) == .sorry)

        lift(&dew)
        #expect(dew.motion == .drag)
        #expect(dew.face(for: .working) == .working)
        #expect(dew.face(for: .sorry) == .sorry)
        dew.cancelPress()
        dew.advance(by: 3)
        #expect(dew.face(for: .working) == .working)
        #expect(dew.face(for: .sorry) == .sorry)
    }

    @Test func dewCondensesOnItsFirstAppearance() {
        var dew = Dew()
        dew.appear()
        #expect(dew.motion == .splash)
        #expect(dew.form == 0)
        #expect(dew.droplets.count == 18)
        dew.advance(by: 2.2)
        #expect(dew.motion == .idle)
        #expect(dew.form == 1)
        #expect(dew.caption?.text == "hi, i'm dew. boop me!")
        dew.appear()
        #expect(dew.droplets.isEmpty)
    }

    @Test func keyboardGreetingsAndDewsNameGetDifferentReplies() {
        var dew = Dew()
        let greeting = "zhi HI".map { dew.type(String($0)) }
        #expect(greeting == [false, false, false, false, false, true])
        #expect(dew.playMood == .love)
        #expect(dew.spin > 0)
        #expect(!dew.sparks.isEmpty)

        let name = "dew".map { dew.type(String($0)) }
        #expect(name == [false, false, true])
        #expect(dew.caption?.text == "that's me!")
    }

    @Test func partyKeepsDewAwakeUntilItEnds() {
        var dew = Dew()
        dew.toggleParty()
        #expect(dew.isPartying)
        #expect(dew.sparks.count == 50)
        #expect(dew.caption?.text == "PARTY MODE")
        dew.advance(by: 26)
        #expect(dew.motion == .idle)
        #expect(dew.partyHue != 0)

        dew.toggleParty()
        #expect(dew.caption?.text == "ok, back to work.")
        dew.advance(by: 26)
        #expect(dew.motion == .sleep)
    }

    @Test func summonDropsDewInAndNudgeOnlyRipples() {
        var dew = Dew()
        dew.nudge()
        #expect(dew.ripples.count == 1)
        #expect(dew.position == .zero)
        #expect(dew.motion == .idle)

        dew.setPlayArea(CGRect(x: -100, y: -90, width: 200, height: 130))
        dew.summon()
        #expect(dew.motion == .fall)
        #expect(dew.position.y == -56)
        dew.advance(by: 6)
        #expect(dew.motion == .idle)
        #expect(dew.position == .zero)
    }

    @Test func dropletsFromASplashAtTheTopStayBelowTheCeiling() {
        var dew = Dew()
        let area = CGRect(x: -150, y: -300, width: 300, height: 300)
        dew.setPlayArea(area)
        lift(&dew)
        dew.release(at: SIMD2<Double>(0, -200), velocity: SIMD2<Double>(0, -1_400))
        var splashed = false
        for _ in 0..<60 {
            dew.advance(by: 1.0 / 60)
            splashed = splashed || dew.motion == .splash
            for drop in dew.droplets {
                #expect(drop.position.y - drop.radius >= area.minY - 0.001)
            }
        }
        #expect(splashed)
    }

    @Test func anAreaWithNoRoomKeepsDewAtHome() {
        var dew = Dew()
        dew.setPlayArea(CGRect(x: -150, y: -300, width: 300, height: 300))
        dew.setPlayArea(CGRect(x: -100, y: -106, width: 200, height: 0))
        dew.summon()
        dew.advance(by: 6)
        #expect(dew.motion == .idle)
        #expect(dew.position == .zero)
    }

    @Test func aFastSideImpactSplashesBeforeDewHitsTheFloor() {
        var dew = Dew()
        dew.setPlayArea(CGRect(x: -80, y: -140, width: 160, height: 140))
        lift(&dew)
        dew.release(at: SIMD2<Double>(42, -58), velocity: SIMD2<Double>(700, 0))
        dew.advance(by: 0.06)
        #expect(dew.position.y < 0)
        #expect(dew.motion == .splash)
        #expect(dew.droplets.count == 18)
    }

    @Test func reduceMotionKeepsTheExtraInteractionsInPlace() {
        var dew = Dew()
        dew.setReduceMotion(true)
        dew.appear()
        #expect(dew.form == 1)
        #expect(dew.caption?.text == "hi, i'm dew. boop me!")
        dew.greet()
        #expect(dew.playMood == .love)
        dew.toggleParty()
        dew.summon()
        dew.nudge()
        dew.advance(by: 0.3)
        #expect(dew.position == .zero)
        #expect(dew.spin == 0)
        #expect(dew.partyHue == 0)
        #expect(dew.droplets.isEmpty)
        #expect(dew.sparks.isEmpty)
        #expect(dew.ripples.isEmpty)
    }

    private func liftedDew() -> Dew {
        var dew = Dew()
        lift(&dew)
        return dew
    }

    private func lift(_ dew: inout Dew) {
        dew.press(at: SIMD2<Double>(6, 0))
        dew.drag(to: SIMD2<Double>(42, -58))
        dew.advance(by: 0.38)
    }

    private func doubleTap(_ dew: inout Dew) {
        dew.tap(at: .zero)
        dew.advance(by: 0.16)
        dew.tap(at: .zero)
    }
}
