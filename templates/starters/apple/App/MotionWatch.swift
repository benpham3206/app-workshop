#if DEBUG
import CoreGraphics
import Foundation

struct MotionFrame {
    let rect: CGRect
    let opacity: Float

    static let distance: CGFloat = 24

    private var span: CGFloat { max(rect.width, rect.height) }

    static func jump(_ before: Self?, _ after: Self?, allowance: CGFloat = distance) -> String? {
        let oldOpacity = before?.opacity ?? 0
        let newOpacity = after?.opacity ?? 0
        if oldOpacity <= 0.05, newOpacity >= 0.95, let after {
            return after.span >= distance ? "appeared across \(points(after.span))" : nil
        }
        if newOpacity <= 0.05, oldOpacity >= 0.95, let before {
            return before.span >= distance ? "vanished across \(points(before.span))" : nil
        }
        guard let before, let after, oldOpacity > 0.05, newOpacity > 0.05 else { return nil }
        let delta = distanceBetween(before.rect, after.rect)
        return delta >= allowance ? "moved or changed size by \(points(delta))" : nil
    }

    static func distanceBetween(_ a: CGRect, _ b: CGRect) -> CGFloat {
        max(abs(a.minX - b.minX), abs(a.minY - b.minY), abs(a.maxX - b.maxX), abs(a.maxY - b.maxY))
    }

    static func leavesClip(from before: CGRect, at last: CGRect, clip: CGRect) -> Bool {
        let dx = last.minX - before.minX
        let dy = last.minY - before.minY
        return !clip.contains(last)
            || (dx > 0 && last.maxX + dx > clip.maxX)
            || (dx < 0 && last.minX + dx < clip.minX)
            || (dy > 0 && last.maxY + dy > clip.maxY)
            || (dy < 0 && last.minY + dy < clip.minY)
    }

    static func ridesMovingClip(from before: CGRect, in oldClip: CGRect, to last: CGRect, in clip: CGRect) -> Bool {
        let dx = last.minX - before.minX
        return before.size == last.size && before.minY == last.minY
            && ((dx > 1 && abs((clip.minX - oldClip.minX) - dx) < 1)
                || (dx < -1 && abs((clip.maxX - oldClip.maxX) - dx) < 1))
    }

    static func points(_ value: CGFloat) -> String { "\(Int(value.rounded())) points" }
}

struct MotionPull {
    private var start: (offset: Double, y: CGFloat)?
    private var previous: (offset: Double, inset: Double, y: CGFloat)?
    private var driftOnLastFrame = false

    mutating func read(y: CGFloat, offset: Double, inset: Double) -> String? {
        defer { previous = (offset, inset, y) }
        // A finger explains the scroll but cannot explain an extra step when the spinner changes the inset.
        if let previous, start != nil, abs(inset - previous.inset) >= MotionFrame.distance {
            let step = abs(y - previous.y + offset - previous.offset)
            if step >= MotionFrame.distance { return "moved or changed size by \(MotionFrame.points(step))" }
        }
        if let start, offset < start.offset {
            let drift = abs(y - start.y + (offset - start.offset))
            defer { driftOnLastFrame = drift >= MotionFrame.distance }
            if drift >= MotionFrame.distance, driftOnLastFrame {
                return "lost the moving list by \(MotionFrame.points(drift))"
            }
        } else {
            start = offset + inset < -2 ? (offset, y) : nil
            driftOnLastFrame = false
        }
        return nil
    }
}

#if os(iOS)
import SwiftUI
import UIKit

extension View {
    @ViewBuilder func watchMotion() -> some View {
        if MotionWatchSwitch.enabled {
            background(MotionWindowReader())
        } else {
            self
        }
    }

    @ViewBuilder func watchMotion(_ label: String, following pull: ListPull) -> some View {
        if MotionWatchSwitch.enabled {
            background(MotionMarker(label: label, pull: pull))
        } else {
            self
        }
    }
}

private struct MotionWindowReader: UIViewRepresentable {
    func makeUIView(context: Context) -> WindowReader { WindowReader() }
    func updateUIView(_ view: WindowReader, context: Context) {}
}

private final class WindowReader: UIView {
    private var watcher: MotionWatch?

    override func didMoveToWindow() {
        super.didMoveToWindow()
        watcher?.stop()
        watcher = window.map(MotionWatch.init)
    }
}

private struct MotionMarker: UIViewRepresentable {
    let label: String
    let pull: ListPull

    func makeUIView(context: Context) -> Marker { Marker() }

    func updateUIView(_ marker: Marker, context: Context) {
        marker.layer.name = label
        marker.pull = pull
    }
}

private final class Marker: UIView {
    weak var pull: ListPull?
}

enum MotionWatchSwitch {
    static let outlines = ProcessInfo.processInfo.arguments.contains("-outline-motion-jumps")
    static let enabled = outlines || ProcessInfo.processInfo.arguments.contains("-watch-motion-jumps")
}

private final class MotionPress: UIGestureRecognizer {
    private(set) var point: CGPoint?
    private(set) var time = 0.0
    /// When a finger last moved more than a tap allows, or let go after moving. What settles after a drag follows it.
    private(set) var dragTime = 0.0
    private var start: CGPoint?

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        start = touches.first?.location(in: view)
        mark(start)
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        if let start, let now = touches.first?.location(in: view), hypot(now.x - start.x, now.y - start.y) >= 8 {
            dragTime = CACurrentMediaTime()
        }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        if let start, let end = touches.first?.location(in: view) {
            if hypot(end.x - start.x, end.y - start.y) < 8 { mark(end) } else { dragTime = CACurrentMediaTime() }
        }
        state = .failed
    }

    override func canPrevent(_ preventedGestureRecognizer: UIGestureRecognizer) -> Bool { false }
    override func canBePrevented(by preventingGestureRecognizer: UIGestureRecognizer) -> Bool { false }

    private func mark(_ point: CGPoint?) {
        self.point = point
        time = CACurrentMediaTime()
    }
}

private final class MotionWatch: NSObject {
    private struct Sample {
        let frame: MotionFrame
        let clip: CGRect
        let layer: CALayer
        let scroll: CGRect?
        let independent: Bool
        let blankOnArrival: Bool

        var inContent: MotionFrame {
            let offset = scroll?.origin ?? .zero
            return MotionFrame(rect: frame.rect.offsetBy(dx: offset.x, dy: offset.y), opacity: frame.opacity)
        }
    }

    private weak var window: UIWindow?
    private var link: CADisplayLink?
    private var older: [ObjectIdentifier: Sample] = [:]
    private var previous: [ObjectIdentifier: Sample] = [:]
    private var windowBounds = CGRect.zero
    private var traits: UITraitCollection?
    private var frameCount = 0
    private var lastTimestamp = 0.0
    /// The jump floor as a speed: 24 points in a sixtieth of a second, scaled by this frame's length.
    private var previousInterval = 0.0
    private var frameSeconds = 0.0
    private var peakSeconds = 0.0
    private var reported: Set<String> = []
    private var pull = MotionPull()
    private let outline = CALayer()
    private let press = MotionPress()
    private var outlineUntil = 0.0
    private let auditFile: URL?

    init(window: UIWindow) {
        self.window = window
        auditFile = ProcessInfo.processInfo.environment["MOTION_AUDIT_TOKEN"].flatMap(UUID.init(uuidString:))
            .map { FileManager.default.temporaryDirectory.appending(path: "motion-\($0.uuidString).log") }
        super.init()
        press.cancelsTouchesInView = false
        press.delaysTouchesBegan = false
        press.delaysTouchesEnded = false
        window.addGestureRecognizer(press)
        outline.borderColor = UIColor.red.cgColor
        outline.borderWidth = 2
        let link = CADisplayLink(target: self, selector: #selector(tick(_:)))
        link.add(to: .main, forMode: .common)
        self.link = link
        write("MOTION WATCH started.")
    }

    func stop() {
        link?.invalidate()
        link = nil
        outline.removeFromSuperlayer()
        window?.removeGestureRecognizer(press)
    }

    @objc private func tick(_ link: CADisplayLink) {
        guard let window else {
            stop()
            return
        }
        guard window.windowScene?.activationState == .foregroundActive, let root = window.layer.presentation() else {
            older.removeAll(keepingCapacity: true)
            previous.removeAll(keepingCapacity: true)
            pull = MotionPull()
            return
        }
        let began = CACurrentMediaTime()
        if outline.superlayer != nil, began >= outlineUntil { outline.removeFromSuperlayer() }
        if window.bounds != windowBounds || window.traitCollection != traits {
            windowBounds = window.bounds
            traits = window.traitCollection
            older.removeAll(keepingCapacity: true)
            previous.removeAll(keepingCapacity: true)
            pull = MotionPull()
        }
        // A late frame cannot tell a jump from a smooth motion that skipped frames, so the comparison starts again after
        // one. A slow simulator has many. While the system presents or dismisses a sheet, the motion is the system's.
        let interval = link.timestamp - lastTimestamp
        lastTimestamp = link.timestamp
        defer { previousInterval = interval }
        if interval > 0.05 || Self.isTransitioning(window.rootViewController, in: window) {
            older.removeAll(keepingCapacity: true)
            previous.removeAll(keepingCapacity: true)
            return
        }
        var current: [ObjectIdentifier: Sample] = [:]
        current.reserveCapacity(previous.count)
        read(window.layer, shown: root, in: root, clip: root.bounds, opacity: 1, scroll: nil, into: &current)
        if !older.isEmpty, !previous.isEmpty, !current.isEmpty {
            compare(current, allowance: MotionFrame.distance * max(1, previousInterval * 60))
        }
        older = previous
        previous = current
        let elapsed = CACurrentMediaTime() - began
        if !current.isEmpty, frameCount < 120 {
            frameCount += 1
            frameSeconds += elapsed
            peakSeconds = max(peakSeconds, elapsed)
            if frameCount == 120 {
                write(
                    String(
                        format: "MOTION WATCH sampled %d frames at %.2f ms mean and %.2f ms peak.",
                        frameCount, 1000 * frameSeconds / Double(frameCount), 1000 * peakSeconds))
            }
        }
    }

    private static func isTransitioning(_ controller: UIViewController?, in window: UIWindow) -> Bool {
        guard let controller else { return false }
        if controller.viewIfLoaded?.window === window, controller.transitionCoordinator != nil { return true }
        if isTransitioning(controller.presentedViewController, in: window) { return true }
        return controller.children.contains { isTransitioning($0, in: window) }
    }

    private func read(
        _ layer: CALayer, shown: CALayer, in root: CALayer, clip: CGRect, opacity: Float, scroll: CGRect?,
        into samples: inout [ObjectIdentifier: Sample]
    ) {
        guard layer !== outline, !shown.isHidden else { return }
        let owner = layer.delegate as? UIView
        // A picker's wheel turns by the system's own rules.
        if owner is UIDatePicker || owner is UIPickerView { return }
        let alpha = opacity * shown.opacity
        let rect = shown.convert(shown.bounds, to: root)
        let clipped = shown.masksToBounds ? clip.intersection(rect) : clip
        guard !clipped.isEmpty else { return }
        let scrolling = owner is UIScrollView ? shown.bounds : scroll
        if rect.intersects(clip),
            owner is Marker || owner is UILabel || owner?.isAccessibilityElement == true
                || shown.contents != nil || shown is CAShapeLayer
        {
            let id = ObjectIdentifier(layer)
            let frame = MotionFrame(rect: rect, opacity: alpha)
            let blankOnArrival =
                if let field = owner as? UITextField, !previous.isEmpty, previous[id] == nil,
                    MotionFrame.jump(nil, frame) != nil
                {
                    Self.isBlankTextField(field, shown: shown)
                } else {
                    false
                }
            samples[id] = Sample(
                frame: frame, clip: clip, layer: layer, scroll: scrolling,
                independent: owner != nil || layer.name != nil || shown is CAShapeLayer, blankOnArrival: blankOnArrival
            )
        }
        for presentation in shown.sublayers ?? [] {
            read(presentation.model(), shown: presentation, in: root, clip: clipped, opacity: alpha, scroll: scrolling, into: &samples)
        }
    }

    private func compare(_ current: [ObjectIdentifier: Sample], allowance: CGFloat) {
        // A backing texture can replace another during redraw. Its identity alone says nothing about new pixels.
        for (id, sample) in current {
            if let marker = sample.layer.delegate as? Marker {
                comparePull(sample, offset: marker.pull?.motionOffset, inset: marker.pull?.motionInset)
                continue
            }
            guard let middle = previous[id] else { continue }
            let before = older[id]
            if let before {
                if MotionFrame.distanceBetween(middle.inContent.rect, sample.inContent.rect) < MotionFrame.distance / 2,
                    let finding = MotionFrame.jump(before.inContent, middle.inContent, allowance: allowance)
                {
                    report(finding, sample: middle)
                }
            } else if middle.independent, !middle.blankOnArrival, middle.scroll == sample.scroll,
                !crossesClip(from: sample, to: middle),
                let finding = MotionFrame.jump(nil, middle.frame)
            {
                report(finding, sample: middle)
            }
        }
        for (id, sample) in previous where current[id] == nil {
            guard sample.independent, !(sample.layer.delegate is Marker), let before = older[id], sample.scroll == nil,
                !crossesClip(from: before, to: sample),
                let finding = MotionFrame.jump(sample.frame, nil)
            else { continue }
            report(finding, sample: sample)
        }
    }

    private static func isBlankTextField(_ field: UITextField, shown: CALayer) -> Bool {
        guard !field.isFirstResponder, !field.hasText, field.placeholder?.isEmpty != false,
            (field.attributedPlaceholder?.length ?? 0) == 0, field.borderStyle == .none
        else { return false }

        let bounds = shown.bounds.integral
        guard bounds.width > 0, bounds.width <= 1024, bounds.height > 0, bounds.height <= 1024 else { return false }
        let width = Int(bounds.width)
        let height = Int(bounds.height)
        guard
            let bitmap = CGContext(
                data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ), let data = bitmap.data
        else { return false }

        bitmap.clear(CGRect(origin: .zero, size: bounds.size))
        bitmap.translateBy(x: -bounds.minX, y: -bounds.minY)
        shown.render(in: bitmap)
        let bytes = data.assumingMemoryBound(to: UInt8.self)
        return (0..<(width * height)).allSatisfy { bytes[$0 * 4 + 3] == 0 }
    }

    private func crossesClip(from before: Sample, to last: Sample) -> Bool {
        MotionFrame.leavesClip(from: before.frame.rect, at: last.frame.rect, clip: last.clip)
            || MotionFrame.ridesMovingClip(from: before.frame.rect, in: before.clip, to: last.frame.rect, in: last.clip)
    }

    private func comparePull(_ sample: Sample, offset: Double?, inset: Double?) {
        guard let offset, let inset else {
            pull = MotionPull()
            return
        }
        if let finding = pull.read(y: sample.frame.rect.midY, offset: offset, inset: inset) {
            report(finding, sample: sample)
        }
    }

    private func report(_ finding: String, sample: Sample) {
        let owner = sample.layer.delegate as? UIView
        if owner is UIControl || owner?.accessibilityTraits.contains(.button) == true,
            CACurrentMediaTime() - press.time < 0.08, let point = press.point, sample.frame.rect.contains(point)
        {
            return
        }
        if let owner = owner as? UITextField, owner.isFirstResponder { return }
        if !(owner is Marker), CACurrentMediaTime() - press.dragTime < 0.4 { return }
        let label = sample.layer.name ?? (owner as? UILabel)?.text ?? owner?.accessibilityLabel ?? "An unnamed view"
        let root = window?.rootViewController
        let visible = root?.presentedViewController ?? root
        let screen = visible?.title ?? visible?.navigationItem.title ?? Product.name
        let key = "\(screen)\n\(label)"
        guard reported.insert(key).inserted else { return }
        let name = label.split(whereSeparator: \.isNewline).joined(separator: " ")
        write("MOTION JUMP. \(name) \(finding) on \(screen).")
        if auditFile != nil {
            let id = ObjectIdentifier(sample.layer)
            let before = older[id]?.frame.rect ?? .null
            let middle = sample.frame.rect
            let chain = sequence(state: owner) { view -> UIView? in
                defer { view = view?.superview }
                return view
            }.prefix(8).map { String(describing: type(of: $0)) }.joined(separator: "/")
            write(
                "MOTION FRAME \(Date().timeIntervalSince1970) \(name): \(before) to \(middle),"
                    + " \(type(of: sample.layer)), \(chain), clip \(sample.clip),"
                    + " inset \(String(describing: window?.safeAreaInsets)).")
        }
        if MotionWatchSwitch.outlines, let window {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            outline.frame = sample.frame.rect.intersection(sample.clip)
            window.layer.addSublayer(outline)
            CATransaction.commit()
            outlineUntil = CACurrentMediaTime() + 1
        }
    }

    private func write(_ line: String) {
        print(line)
        guard let auditFile else { return }
        do {
            let bytes = Data((line + "\n").utf8)
            if !FileManager.default.fileExists(atPath: auditFile.path) {
                try bytes.write(to: auditFile)
            } else {
                let file = try FileHandle(forWritingTo: auditFile)
                defer { try? file.close() }
                try file.seekToEnd()
                try file.write(contentsOf: bytes)
            }
        } catch {
            print("MOTION WATCH could not write its audit. \(error.localizedDescription)")
        }
    }
}
#endif
#endif
