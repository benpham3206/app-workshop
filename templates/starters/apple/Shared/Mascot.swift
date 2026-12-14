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

/// Dew measures travel in points at its usual 72-point size. The view scales input and drawing together.
struct Dew {
    enum Motion {
        case idle, drag, fall, splash, glide, sleep
    }

    enum PlayMood {
        case neutral, happy, love, dizzy
    }

    struct Ripple {
        let id: Int
        let origin: SIMD2<Double>
        let strength: Double
        let began: Double
    }

    struct Droplet: Identifiable {
        let id: Int
        let radius: Double
        var position: SIMD2<Double>
        var velocity: SIMD2<Double>
    }

    struct Spark: Identifiable {
        let id: Int
        let size: Double
        let lifetime: Double
        var age = 0.0
        var position: SIMD2<Double>
        var velocity: SIMD2<Double>
    }

    struct Caption {
        let text: String
        let began: Double
        let ends: Double
    }

    private(set) var motion = Motion.idle
    private(set) var position = SIMD2<Double>.zero
    private(set) var velocity = SIMD2<Double>.zero
    private(set) var look = SIMD2<Double>.zero
    private(set) var squash = 0.0
    private(set) var frost = 0.0
    private(set) var frostOrigin = SIMD2<Double>(0, -1)
    private(set) var isFrosted = false
    private(set) var playMood = PlayMood.neutral
    private(set) var elapsed = 0.0
    private(set) var form = 1.0
    private(set) var ripples: [Ripple] = []
    private(set) var droplets: [Droplet] = []
    private(set) var sparks: [Spark] = []
    private(set) var isPartying = false
    private(set) var spin = 0.0
    private(set) var caption: Caption?
    private(set) var isPressed = false

    private var reduceMotion = false
    private var pointer: SIMD2<Double>?
    private var pressLocation = SIMD2<Double>.zero
    private var grab = SIMD2<Double>.zero
    private var dragTarget = SIMD2<Double>.zero
    private var wokeOnPress = false
    private var squashVelocity = 0.0
    private var stateBegan = 0.0
    private var frostedTarget: Double { isFrosted || motion == .sleep ? 1 : 0 }
    private var lastTouch = 0.0
    private var lastTap: Double?
    private var restTime = 0.0
    private var hardRelease = false
    private var playEnds = 0.0
    private var nextBlink = 2.5
    private var blinkBegan: Double?
    private var boops = 0
    private var nextRipple = 0
    private var nextSpark = 0
    private var nextPartyBeat = 0.0
    private var introPending = false
    private var introduced = false
    private var typed = ""
    private var playArea = CGRect(x: -144, y: -148, width: 288, height: 148)

    var blink: Double {
        guard let blinkBegan else { return 1 }
        return 1 - 0.92 * sin(.pi * min(1, (elapsed - blinkBegan) / 0.145))
    }

    var isHovering: Bool {
        guard let pointer else { return false }
        return motion != .sleep && motion != .drag && speed(pointer - position) <= 34
    }
    var stretch: Double { motion == .splash ? 0 : min(0.32, speed(velocity) / 1_130) }
    var captionOpacity: Double {
        guard let caption else { return 0 }
        let fadeIn = reduceMotion ? 1 : (elapsed - caption.began) / 0.09
        return min(1, fadeIn, (caption.ends - elapsed) / 0.26)
    }

    var partyHue: Double { isPartying && !reduceMotion ? elapsed * 144 : 0 }

    var sleepSymbol: Double? {
        let age = elapsed - stateBegan
        guard motion == .sleep, !reduceMotion, age < 2.1 else { return nil }
        let beat = age.truncatingRemainder(dividingBy: 1.25)
        return beat < 0.85 ? beat / 0.85 : nil
    }

    var needsFrames: Bool {
        let moving = switch motion {
        case .drag: position != dragTarget || velocity != .zero
        case .fall, .splash, .glide: true
        case .idle, .sleep: false
        }
        let captionFading = caption.map {
            (!reduceMotion && elapsed < $0.began + 0.09) || elapsed >= $0.ends - 0.26
        } ?? false
        return moving || squash != 0 || squashVelocity != 0 || frost != frostedTarget || look != lookTarget
            || !ripples.isEmpty || !sparks.isEmpty || spin != 0 || sleepSymbol != nil
            || (isPartying && !reduceMotion) || blinkBegan != nil || captionFading
    }

    var nextWake: Double? { needsFrames ? nil : nextEvent }

    private var nextEvent: Double? {
        var event = Double.infinity
        if motion == .idle && !isPressed && !isPartying { event = lastTouch + 25 }
        if motion == .sleep && !reduceMotion && elapsed < stateBegan + 1.25 {
            event = min(event, stateBegan + 1.25)
        }
        if motion != .sleep && !reduceMotion { event = min(event, nextBlink) }
        if playMood != .neutral { event = min(event, playEnds) }
        if let caption { event = min(event, caption.ends - 0.26) }
        return event.isFinite ? event : nil
    }

    func face(for appMood: MascotMood) -> MascotMood {
        switch appMood {
        case .working, .sorry, .pleased: appMood
        case .resting:
            motion != .sleep && (playMood == .happy || playMood == .love || isHovering) ? .pleased : .resting
        }
    }

    mutating func setReduceMotion(_ enabled: Bool) {
        guard enabled != reduceMotion else { return }
        reduceMotion = enabled
        nextBlink = elapsed + 2.5
        guard enabled else { return }
        if motion == .fall || motion == .glide || motion == .splash { changeMotion(to: .idle) }
        position = .zero
        velocity = .zero
        dragTarget = .zero
        squash = 0
        squashVelocity = 0
        frost = frostedTarget
        form = 1
        ripples.removeAll()
        droplets.removeAll()
        sparks.removeAll()
        spin = 0
        if introPending { finishIntro() }
        blinkBegan = nil
        look = .zero
    }

    mutating func setPlayArea(_ area: CGRect) {
        // With too little room to play in, Dew keeps to the spot it rests on until there is room again.
        guard area.width > 68, area.height > 68, area.minY < -34 else {
            playArea = CGRect(x: -35, y: -70, width: 70, height: 70)
            return
        }
        playArea = area
    }

    mutating func appear() {
        guard !introduced, !introPending else { return }
        lastTouch = elapsed
        if reduceMotion {
            finishIntro()
            return
        }
        introPending = true
        changeMotion(to: .splash)
        stateBegan -= 0.55
        form = 0
        droplets = (0..<18).map { index in
            let angle = Double(index) * 2 * .pi / 18
            let spread = 48 + Double(index * 7 % 18) * 4
            return Droplet(
                id: index,
                radius: 6 + Double(index % 5),
                position: SIMD2<Double>(cos(angle) * spread, sin(angle) * spread * 0.7),
                velocity: SIMD2<Double>(-sin(angle) * 88, cos(angle) * 70)
            )
        }
    }

    mutating func type(_ characters: String) -> Bool {
        wake()
        nudge(strength: 0.12)
        guard characters.count == 1 else { return false }
        typed = String((typed + characters.lowercased()).suffix(12))
        if typed.range(of: #"(^|[^A-Za-z0-9_])(hi|hey|hello|yo)$"#, options: .regularExpression) != nil {
            greet()
        } else if typed.hasSuffix("dew") {
            say(["that's me!"], for: 1.6)
            express(.love, for: 2.4)
            if !reduceMotion { squashVelocity = -9 }
        } else {
            return false
        }
        typed = ""
        return true
    }

    mutating func greet() {
        wake()
        express(.love, for: 2.6)
        if !reduceMotion {
            squashVelocity = -10
            spin = 2 * .pi
        }
        burst(14)
        say(["hi!!", "hello hello", "oh hi there", "hey! i'm dew"], for: 2)
    }

    mutating func summon() {
        guard motion != .splash else { return }
        wake()
        cancelPress()
        say(["you rang?", "dew, reporting for duty", "incoming!"], for: 1.6)
        guard !reduceMotion else { return }
        let spread = min(playArea.width * 0.2, playArea.width / 2 - 34)
        position = SIMD2<Double>(playArea.midX + Double.random(in: -spread...spread), playArea.minY + 34)
        velocity = SIMD2<Double>(Double.random(in: -125...125), 75)
        hardRelease = false
        restTime = 1.2
        changeMotion(to: .fall)
    }

    mutating func toggleParty() {
        isPartying.toggle()
        if isPartying {
            wake()
            nextPartyBeat = elapsed + 0.75
            if !reduceMotion {
                squashVelocity = -12
                spin = 4 * .pi
            }
            burst(50)
            say(["PARTY MODE"], for: 1.8)
        } else {
            lastTouch = elapsed
            say(["ok, back to work."], for: 1.4)
        }
    }

    mutating func nudge(strength: Double = 0.15) {
        if form > 0.9 { ripple(at: SIMD2<Double>(Double.random(in: -0.5...0.5), -0.6), strength: strength) }
    }

    mutating func togglePhase(at origin: SIMD2<Double> = SIMD2<Double>(0, -1)) {
        wake()
        lastTap = nil
        isFrosted.toggle()
        frostOrigin = speed(origin) > 0.05 ? origin : SIMD2<Double>(0, -1)
        if reduceMotion { frost = frostedTarget }
        ripple(at: origin, strength: 0.6)
        express(isFrosted ? .neutral : .happy, for: 2)
        if isFrosted { say(["frosted mode", "brr. frosty.", "going matte"], for: 1.6) }
        else { say(["liquid again", "ahh, clear", "melty"], for: 1.6) }
    }

    mutating func press(at point: SIMD2<Double>) {
        guard motion != .splash else { return }
        wokeOnPress = wake()
        isPressed = true
        pressLocation = point
        grab = position - point
    }

    mutating func drag(to point: SIMD2<Double>) {
        guard isPressed else { return }
        lastTouch = elapsed
        if motion != .drag {
            guard speed(point - pressLocation) > 6 else { return }
            changeMotion(to: .drag)
            lastTap = nil
            say(["wheee!", "where are we going?", "up up up", "gently, i slosh"], for: 1.3)
            express(.happy, for: 2)
        }
        if !reduceMotion { dragTarget = point + grab }
    }

    mutating func release(at point: SIMD2<Double>, velocity releaseVelocity: SIMD2<Double>) {
        guard isPressed else { return }
        drag(to: point)
        isPressed = false
        if motion == .drag {
            if reduceMotion {
                changeMotion(to: .idle)
            } else {
                velocity = releaseVelocity
                let releaseSpeed = speed(velocity)
                if releaseSpeed > 1_280 { velocity *= 1_280 / releaseSpeed }
                hardRelease = releaseSpeed > 470
                restTime = 1.6
                changeMotion(to: .fall)
            }
        } else {
            tap(at: point, keepWakeLine: wokeOnPress)
        }
    }

    mutating func cancelPress() {
        guard isPressed else { return }
        isPressed = false
        lastTap = nil
        if motion == .drag {
            velocity = .zero
            changeMotion(to: reduceMotion ? .idle : .glide)
        }
    }

    mutating func tap(at point: SIMD2<Double>, keepWakeLine: Bool = false) {
        guard motion != .splash else { return }
        let justWoke = wake()
        let origin = (point - position) / 34
        if let lastTap, elapsed - lastTap < 0.32 {
            togglePhase(at: origin)
            return
        }

        lastTap = elapsed
        boops += 1
        express(boops.isMultiple(of: 5) ? .love : .happy, for: 1.6)
        ripple(at: origin, strength: 1)
        burst(10 + min(30, boops * 2))
        if !reduceMotion {
            squashVelocity = -11
            velocity.y = -196
            hardRelease = false
            if motion != .fall {
                restTime = 0.2
                changeMotion(to: .fall)
            }
        }
        if !justWoke && !keepWakeLine { sayBoop() }
    }

    mutating func hover(at point: SIMD2<Double>?) {
        defer { pointer = point }
        guard let point else { return }
        let justWoke = wake()
        if pointer == nil {
            ripple(at: (point - position) / 34, strength: 0.35)
            if !justWoke && motion == .idle && Double.random(in: 0..<1) < 0.3 {
                say(["oh, hello", "*jiggles*", "boop? boop.", "careful, i'm mostly water"], for: 1.5)
            }
        }
    }

    mutating func advance(by duration: Double) {
        let end = elapsed + duration
        while elapsed < end {
            // Small steps keep springs stable. Between events a still Dew can skip ahead.
            let step = needsFrames ? 1.0 / 120 : max(0.000_001, (nextEvent ?? end) - elapsed)
            let time = min(end, elapsed + step)
            let dt = time - elapsed
            elapsed = time
            advanceMotion(by: dt)
            advanceFace(by: dt)
            if motion == .idle && !isPressed && !isPartying && elapsed >= lastTouch + 25 {
                changeMotion(to: .sleep)
                blinkBegan = nil
                frostOrigin = SIMD2<Double>(0.2, -1)
                if reduceMotion { frost = frostedTarget }
                say(["zz… frosting over for a nap"], for: 2.2)
            }
        }
    }

    private mutating func advanceMotion(by dt: Double) {
        switch motion {
        case .idle, .sleep:
            break
        case .drag:
            guard !reduceMotion else { break }
            let previous = position
            position += (dragTarget - position) * (1 - pow(0.00002, dt))
            if speed(dragTarget - position) < 0.05 { position = dragTarget }
            velocity = position == dragTarget ? .zero : (position - previous) / dt
        case .fall:
            fall(by: dt)
        case .splash:
            gatherDroplets(by: dt)
        case .glide:
            velocity -= (40 * position + 2 * sqrt(40.0) * velocity) * dt
            position += velocity * dt
            if speed(position) < 0.5 && speed(velocity) < 3 {
                position = .zero
                velocity = .zero
                changeMotion(to: .idle)
                squashVelocity = -5
            }
        }

        if squash != 0 || squashVelocity != 0 {
            squashVelocity += (-220 * squash - 9 * squashVelocity) * dt
            squash += squashVelocity * dt
            if abs(squash) < 0.04 && abs(squashVelocity) < 0.6 {
                squash = 0
                squashVelocity = 0
            }
        }
        if isPartying && !reduceMotion && elapsed >= nextPartyBeat {
            nextPartyBeat = elapsed + Double.random(in: 0.5...1.3)
            if motion == .idle {
                squashVelocity = -10
                burst(6)
                nudge(strength: 0.7)
            }
        }
        spin *= pow(0.02, dt)
        if spin < 0.004 { spin = 0 }
        ripples.removeAll { elapsed >= $0.began + 0.85 }
        for index in sparks.indices {
            sparks[index].age += dt
            sparks[index].velocity.y += 340 * dt
            sparks[index].velocity *= pow(0.3, dt)
            sparks[index].position += sparks[index].velocity * dt
        }
        sparks.removeAll { $0.age >= $0.lifetime }
    }

    private mutating func advanceFace(by dt: Double) {
        if playMood != .neutral && elapsed >= playEnds { playMood = .neutral }
        if let caption, elapsed >= caption.ends { self.caption = nil }

        if motion == .sleep || reduceMotion {
            blinkBegan = nil
        } else if elapsed >= nextBlink {
            blinkBegan = elapsed
            nextBlink = elapsed + (Double.random(in: 0..<1) < 0.2 ? 0.2 : Double.random(in: 2...6))
        } else if let blinkBegan, elapsed >= blinkBegan + 0.145 {
            self.blinkBegan = nil
        }

        let frostTarget = frostedTarget
        frost += (frostTarget - frost) * (1 - pow(0.25, dt))
        if reduceMotion || abs(frost - frostTarget) < 0.015 { frost = frostTarget }

        let target = lookTarget
        look += (target - look) * (1 - pow(0.0005, dt))
        if speed(target - look) < 0.015 { look = target }
    }

    private var lookTarget: SIMD2<Double> {
        if reduceMotion { return .zero }
        if motion == .sleep { return SIMD2<Double>(0, 0.5) }
        if motion == .drag || motion == .fall { return clamped(velocity / 565) }
        guard let pointer else { return .zero }
        return clamped((pointer - position) / 38)
    }

    private mutating func fall(by dt: Double) {
        velocity.y += 1_130 * dt
        velocity.x *= pow(0.7, dt)
        position += velocity * dt
        if let hit = bounceOffWalls(), reactToImpact(hit.speed, direction: hit.direction) { return }
        guard position.y >= 0 else { return }
        position.y = 0
        guard velocity.y >= 0 else { return }

        let impact = velocity.y
        if reactToImpact(hardRelease ? max(471, impact) : impact, direction: SIMD2<Double>(0, 1)) { return }
        hardRelease = false
        let ice = isFrosted || frost >= 0.5
        if impact > 83 {
            squashVelocity = -min(26, impact / 26)
            velocity.y = -impact * (ice ? 0.55 : 0.38)
            velocity.x *= 0.85
        } else {
            velocity = .zero
            restTime -= dt
            if restTime <= 0 {
                changeMotion(to: .glide)
                if Double.random(in: 0..<1) < 0.5 {
                    say(["stuck the landing", "10/10 throw", "floating home now", "the floor is cold"], for: 1.4)
                }
            }
        }
    }

    private mutating func bounceOffWalls() -> (speed: Double, direction: SIMD2<Double>)? {
        let left = playArea.minX + 34
        let right = playArea.maxX - 34
        let ceiling = playArea.minY + 34
        if position.x < left && velocity.x < 0 {
            position.x = left
            let impact = -velocity.x
            velocity.x *= -0.55
            return (impact, SIMD2<Double>(-1, 0))
        }
        if position.x > right && velocity.x > 0 {
            position.x = right
            let impact = velocity.x
            velocity.x *= -0.55
            return (impact, SIMD2<Double>(1, 0))
        }
        if position.y < ceiling && velocity.y < 0 {
            position.y = ceiling
            let impact = -velocity.y
            velocity.y *= -0.4
            return (impact, SIMD2<Double>(0, -1))
        }
        return nil
    }

    private mutating func reactToImpact(_ impact: Double, direction: SIMD2<Double>) -> Bool {
        guard impact > 83 else { return false }
        ripple(at: direction, strength: min(1.4, impact / 450))
        guard impact > 470 else { return false }
        if isFrosted || frost >= 0.5 {
            say(["clink!", "ow, frozen", "ice doesn't splash, sorry"], for: 1.3)
            burst(12)
            return false
        }
        splash()
        return true
    }

    private mutating func splash() {
        changeMotion(to: .splash)
        form = 0
        droplets = (0..<18).map { index in
            let angle = Double(index) * 2 * .pi / 18
            let spread = Double(index * 7 % 18) / 17
            return Droplet(
                id: index,
                radius: 34 * (0.22 + spread * 0.22),
                position: position + SIMD2<Double>(cos(angle) * 13, sin(angle) * 10),
                velocity: SIMD2<Double>(cos(angle) * (150 + spread * 230), -120 - abs(sin(angle)) * 130 - spread * 90)
            )
        }
        burst(30)
        express(.dizzy, for: 3.5)
        say(["SPLOOSH", "aaaa—", "i'm everywhere!"], for: 1.2)
    }

    private mutating func gatherDroplets(by dt: Double) {
        let age = elapsed - stateBegan
        for index in droplets.indices {
            var drop = droplets[index]
            if age < 0.9 {
                drop.velocity.y += 980 * dt
                drop.velocity *= pow(0.6, dt)
                drop.position += drop.velocity * dt
                let floor = 34 - drop.radius
                let left = playArea.minX + drop.radius
                let right = playArea.maxX - drop.radius
                if drop.position.x < left || drop.position.x > right {
                    drop.position.x = min(right, max(left, drop.position.x))
                    drop.velocity.x *= -0.6
                }
                // A splash near the top would send droplets over the title and the toolbar.
                let ceiling = playArea.minY + drop.radius
                if drop.position.y < ceiling {
                    drop.position.y = ceiling
                    drop.velocity.y *= -0.35
                }
                if drop.position.y > floor {
                    drop.position.y = floor
                    drop.velocity.y *= -0.35
                    drop.velocity.x *= 0.8
                }
            } else {
                let spring = 18 + 60 * min(1, (age - 0.9) * 1.2)
                drop.velocity = (drop.velocity + (position - drop.position) * spring * dt) * (1 - 6 * dt)
                drop.position += drop.velocity * dt
            }
            droplets[index] = drop
        }
        if age >= 0.9 {
            let center = position
            droplets.removeAll { hypot($0.position.x - center.x, $0.position.y - center.y) < 18 }
        }
        let gathered = 1 - Double(droplets.count) / 18
        form += (gathered - form) * (1 - pow(0.0005, dt))
        if droplets.isEmpty && form > 0.97 {
            form = 1
            velocity = .zero
            squashVelocity = -12
            ripple(at: SIMD2<Double>(0, -0.8), strength: 1)
            ripple(at: SIMD2<Double>(0.6, 0.3), strength: 0.7)
            changeMotion(to: .glide)
            if introPending { finishIntro() }
            else { say(["…and we're whole again", "all droplets accounted for", "that was fun"], for: 1.7) }
        }
    }

    private mutating func finishIntro() {
        introPending = false
        introduced = true
        say(["hi, i'm dew. boop me!"], for: 3.2)
        express(.happy, for: 2.4)
    }

    private mutating func burst(_ count: Int) {
        guard !reduceMotion else { return }
        for _ in 0..<count {
            let angle = Double.random(in: 0..<(2 * .pi))
            let direction = SIMD2<Double>(cos(angle), sin(angle))
            let speed = Double.random(in: 60...155)
            sparks.append(Spark(
                id: nextSpark,
                size: Double.random(in: 1.35...3.3),
                lifetime: Double.random(in: 0.9...1.6),
                position: position + direction * 20,
                velocity: direction * speed + SIMD2<Double>(0, -83)
            ))
            nextSpark += 1
        }
        if sparks.count > 120 { sparks.removeFirst(sparks.count - 120) }
    }

    @discardableResult
    private mutating func wake() -> Bool {
        lastTouch = elapsed
        guard motion == .sleep else { return false }
        changeMotion(to: .idle)
        nextBlink = elapsed + 2.5
        if reduceMotion { frost = frostedTarget }
        else { squashVelocity = -8 }
        say(["i'm up! i'm up.", "was not sleeping. was condensing.", "huh? oh hi"], for: 1.5)
        express(.happy, for: 1.5)
        return true
    }

    private mutating func changeMotion(to next: Motion) {
        motion = next
        stateBegan = elapsed
    }

    private mutating func express(_ mood: PlayMood, for duration: Double) {
        playMood = mood
        playEnds = elapsed + duration
    }

    private mutating func ripple(at origin: SIMD2<Double>, strength: Double) {
        guard !reduceMotion else { return }
        if ripples.count == 6 { ripples.removeFirst() }
        ripples.append(Ripple(id: nextRipple, origin: clamped(origin), strength: strength * (1 - frost * 0.75), began: elapsed))
        nextRipple += 1
    }

    private mutating func sayBoop() {
        switch boops {
        case 1: say(["boop received."], for: 1.4)
        case 10: say(["you really like booping, huh"], for: 1.4)
        case 25: say(["i'm filing a boop complaint."], for: 1.4)
        default:
            if isFrosted || frost > 0.5 {
                say(["tink!", "*frosty boop*", "cold, huh?", "double-tap to melt me"], for: 1.4)
            } else {
                say(["boop!", "hehe", "again!", "bloop", "ripple ripple", "that tickles", "one more"], for: 1.4)
            }
        }
    }

    private mutating func say(_ lines: [String], for duration: Double) {
        if let line = lines.randomElement() {
            caption = Caption(text: line, began: elapsed, ends: elapsed + duration)
        }
    }

    private func speed(_ vector: SIMD2<Double>) -> Double {
        hypot(vector.x, vector.y)
    }

    private func clamped(_ vector: SIMD2<Double>) -> SIMD2<Double> {
        SIMD2<Double>(min(1, max(-1, vector.x)), min(1, max(-1, vector.y)))
    }
}

/// The key for the one mascot setting. A person who does not want a character on screen turns it
/// off in the app's settings, and the empty screens show a plain symbol.
enum MascotSetting {
    static let key = "mascot.shown"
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
            Toggle("Show Dew", isOn: $showsMascot)
        } footer: {
            Text("Dew is the character on the empty screens.")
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
    @State private var dew = Dew()
    @State private var start = ContinuousClock.now
    @State private var isPleased = false
    @AppStorage(MascotSetting.key) private var showsMascot = true
    @State private var celebration: Task<Void, Never>?
    @GestureState private var gestureActive = false
    #if !os(watchOS)
    @FocusState private var dewFocused: Bool
    #endif
    #if !os(macOS)
    @State private var showControls = false
    #endif
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @ScaledMetric(relativeTo: .largeTitle) private var size = 72.0
    @ScaledMetric(relativeTo: .caption) private var captionWidth = 96.0

    private var mood: MascotMood {
        let phaseMood = task.phase.mood
        return isPleased && phaseMood == .resting ? .pleased : phaseMood
    }

    private var nextWake: Double? { scenePhase == .active ? dew.nextWake : nil }

    var body: some View {
        TimelineView(.animation(paused: !dew.needsFrames || scenePhase != .active)) { timeline in
            MascotArt(mood: mood, dew: dew)
                .allowsHitTesting(false)
                .overlay { interaction }
                .overlay { caption }
                .onChange(of: timeline.date) {
                    if scenePhase == .active && dew.needsFrames { advanceClock() }
                }
        }
        .frame(width: size, height: size)
        .background { playArea }
        .coordinateSpace(.named("dewHome"))
        #if !os(watchOS)
        .focusable()
        .focused($dewFocused)
        .onKeyPress(phases: [.down, .repeat]) { key in
            guard key.modifiers.intersection([.command, .control, .option]).isEmpty else { return .ignored }
            advanceClock()
            return dew.type(key.characters) ? .handled : .ignored
        }
        #endif
        #if !os(macOS)
        .confirmationDialog("Dew", isPresented: $showControls) { controls }
        #endif
        .accessibilityHidden(true)
        .task(id: nextWake) {
            guard let time = nextWake else { return }
            do {
                try await ContinuousClock().sleep(until: start.advanced(by: .seconds(time)))
                if !Task.isCancelled { advanceClock() }
            } catch {
                // SwiftUI cancels the old wake time when the schedule changes.
            }
        }
        .onAppear {
            resumeClock()
            dew.setReduceMotion(reduceMotion)
            dew.appear()
        }
        .onChange(of: scenePhase) {
            if scenePhase == .active { resumeClock() }
            else { dew.cancelPress() }
        }
        .onChange(of: reduceMotion) {
            advanceClock()
            dew.setReduceMotion(reduceMotion)
        }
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
            dew.cancelPress()
        }
    }

    @ViewBuilder
    private var interaction: some View {
        if dew.motion != .splash {
            let orb = Circle()
                .fill(.clear)
                .contentShape(Circle())
                .frame(width: size * 0.94, height: size * 0.94)
            #if os(watchOS)
            orb.onTapGesture(coordinateSpace: .named("dewHome")) { location in
                guard !showControls else { return }
                advanceClock()
                dew.tap(at: point(location))
            }
            .simultaneousGesture(openControls)
            .offset(x: dew.position.x * size / 72, y: dew.position.y * size / 72)
            #else
            orb.gesture(dragGesture)
                #if os(macOS)
                .contextMenu { controls }
                #else
                .simultaneousGesture(openControls)
                #endif
                .onContinuousHover(coordinateSpace: .named("dewHome")) { phase in
                    advanceClock()
                    switch phase {
                    case .active(let location): dew.hover(at: point(location))
                    case .ended: dew.hover(at: nil)
                    }
                }
                .offset(x: dew.position.x * size / 72, y: dew.position.y * size / 72)
                .onChange(of: gestureActive) {
                    if !gestureActive && dew.isPressed {
                        advanceClock()
                        dew.cancelPress()
                    }
                }
            #endif
        }
    }

    private var playArea: some View {
        Color.clear
            .containerRelativeFrame([.horizontal, .vertical])
            .onGeometryChange(for: CGRect.self) { proxy in
                // Dew plays below the bars, so a throw never puts droplets over the title or a toolbar button.
                let insets = proxy.safeAreaInsets
                let frame = proxy.frame(in: .named("dewHome"))
                return CGRect(
                    x: frame.minX + insets.leading,
                    y: frame.minY + insets.top,
                    width: max(0, frame.width - insets.leading - insets.trailing),
                    height: max(0, frame.height - insets.top - insets.bottom)
                )
            } action: { frame in
                let scale = 72 / size
                dew.setPlayArea(CGRect(
                    x: (frame.minX - size / 2) * scale,
                    y: (frame.minY - size / 2) * scale,
                    width: frame.width * scale,
                    height: frame.height * scale
                ))
            }
            .allowsHitTesting(false)
    }

    @ViewBuilder
    private var controls: some View {
        Button("Say Hello") {
            advanceClock()
            dew.greet()
        }
        Button("Summon Dew") {
            advanceClock()
            dew.summon()
        }
        Button(dew.isPartying ? "End Party Mode" : "Start Party Mode") {
            advanceClock()
            dew.toggleParty()
        }
        Button(dew.isFrosted ? "Melt Dew" : "Frost Dew") {
            advanceClock()
            dew.togglePhase()
        }
        Button("Nudge Dew") {
            advanceClock()
            dew.nudge()
        }
        #if !os(watchOS)
        // The way out is where a person looks for it. The settings bring Dew back. Apple Watch
        // has no settings screen, so there Dew stays.
        Button("Hide Dew") { showsMascot = false }
        #endif
    }

    #if !os(macOS)
    private var openControls: some Gesture {
        LongPressGesture(minimumDuration: 0.5, maximumDistance: 6)
            .onEnded { _ in
                advanceClock()
                dew.cancelPress()
                showControls = true
            }
    }
    #endif

    #if !os(watchOS)
    private var dragGesture: some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .named("dewHome"))
            .updating($gestureActive) { _, active, _ in active = true }
            .onChanged { value in
                #if !os(macOS)
                guard !showControls else { return }
                #endif
                advanceClock()
                if !dew.isPressed {
                    dewFocused = true
                    dew.press(at: point(value.startLocation))
                }
                dew.drag(to: point(value.location))
            }
            .onEnded { value in
                advanceClock()
                let velocity = SIMD2<Double>(value.velocity.width, value.velocity.height) * (72 / size)
                dew.release(at: point(value.location), velocity: velocity)
            }
    }

    #endif

    @ViewBuilder
    private var caption: some View {
        if let caption = dew.caption {
            Text(verbatim: caption.text)
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .frame(width: captionWidth)
                .opacity(dew.captionOpacity)
                .offset(x: dew.position.x * size / 72, y: dew.position.y * size / 72 - size * 0.75)
                .allowsHitTesting(false)
        }
    }

    private func point(_ location: CGPoint) -> SIMD2<Double> {
        SIMD2<Double>(location.x - size / 2, location.y - size / 2) * (72 / size)
    }

    private func resumeClock() {
        start = ContinuousClock.now.advanced(by: .seconds(-dew.elapsed))
    }

    private func advanceClock() {
        let now = start.duration(to: .now) / .seconds(1)
        let span = now - dew.elapsed
        if dew.needsFrames && span > 0.25 {
            dew.advance(by: 0.25)
            resumeClock()
        } else {
            dew.advance(by: span)
        }
    }
}
