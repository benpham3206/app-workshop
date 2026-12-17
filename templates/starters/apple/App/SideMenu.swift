#if os(iOS)
import SwiftUI
import UIKit

/// A menu under the first screen on iPhone. The screen slides right with the finger and uncovers it.
///
/// An app whose `settings_entry` is three lines gets it on an iPhone; the three lines open it too. An app with the gear
/// keeps its settings sheet and has no swipe. iPad and Mac keep the system's sidebar. Apple's Sidebars page (Human Interface
/// Guidelines, read 2026-12-16) says "Consider using a tab bar first", so this menu is a choice for an app with a few places,
/// not Apple's default.
///
/// Which swipe wins: a drag that starts within 28 points of the leading edge opens the menu, over a row too. Anywhere else
/// a drag toward the trailing side on a row is the row's own swipe, as pinning is, and on anything else it opens the menu.
/// The owner says when the menu may open: never over a result's page, where the edge swipe goes back, and never while a
/// search is typed or a sheet is up.
struct SideMenuHost<Content: View, Menu: View>: View {
    @Binding var isOpen: Bool
    /// Whether a swipe or the button may open it now.
    let mayOpen: Bool
    @ViewBuilder let content: Content
    @ViewBuilder let menu: Menu

    /// How far the screen has moved, from 0 (closed) to the menu's width (open).
    @State private var offset: CGFloat = 0
    @State private var screenWidth: CGFloat = 0
    @State private var dragging = false
    /// Whether the menu is in the view at all. Closed and still, it is not, so VoiceOver and Apple's audit never meet its
    /// invisible words. It leaves only after the screen has closed over it.
    @State private var drawerShown = false
    /// Whether letting go now would leave the menu open, which a haptic marks each time it changes.
    @State private var opensOnRelease = false
    @AccessibilityFocusState private var closeFocused: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// About the corner radius of an iPhone 17 Pro's display, in points, which the moving screen takes on.
    private static var corner: CGFloat { 60 }
    private var menuWidth: CGFloat { min(screenWidth * 0.8, 340) }
    private var progress: CGFloat { menuWidth > 0 ? min(max(offset / menuWidth, 0), 1) : 0 }

    var body: some View {
        ZStack(alignment: .leading) {
            Color(.secondarySystemBackground)
                .ignoresSafeArea()
            if reduceMotion {
                // The screen stays where it is, and the menu fades in over it.
                screen
                if drawerShown {
                    drawer
                        .background(Color(.secondarySystemBackground).ignoresSafeArea())
                }
            } else {
                if drawerShown { drawer }
                screen
            }
        }
        .onGeometryChange(for: CGFloat.self) {
            $0.size.width
        } action: { width in
            screenWidth = width
            if isOpen, !dragging { offset = menuWidth }
        }
        .gesture(
            MenuPan(
                mayOpen: mayOpen, isOpen: isOpen, began: began, moved: moved, ended: ended)
        )
        .onChange(of: isOpen) { _, open in
            // The button and the escape gesture change it. A finger has already settled the screen when it lets go.
            opensOnRelease = open
            guard !dragging, offset != (open ? menuWidth : 0) else { return }
            settle(open: open, velocity: 0)
        }
        .onChange(of: mayOpen) { _, may in
            if !may, isOpen { isOpen = false }
        }
        .accessibilityAction(.escape) {
            if isOpen { isOpen = false }
        }
        .modifier(MenuFeel(opensOnRelease: opensOnRelease, dragging: dragging))
    }

    private var screen: some View {
        content
            // The mask covers the whole screen, so the bars and the list under them stay drawn into the safe areas.
            .mask {
                RoundedRectangle(cornerRadius: reduceMotion ? 0 : Self.corner * progress, style: .continuous)
                    .ignoresSafeArea()
            }
            .shadow(color: .black.opacity(reduceMotion ? 0 : 0.16 * progress), radius: 24, x: -4)
            .offset(x: reduceMotion ? 0 : offset)
            .allowsHitTesting(!isOpen && !dragging)
            .accessibilityHidden(isOpen)
            .overlay(alignment: .leading) {
                if isOpen && !dragging {
                    // The strip of the screen that still shows closes the menu when tapped.
                    Color.clear
                        .contentShape(.rect)
                        .frame(width: max(screenWidth - (reduceMotion ? menuWidth : 0), 0))
                        .offset(x: reduceMotion ? menuWidth : offset)
                        .onTapGesture { isOpen = false }
                        .accessibilityHidden(true)
                }
            }
    }

    private var drawer: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(Product.name)
                    .font(.title2.bold())
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                Button {
                    isOpen = false
                } label: {
                    Label("Close Menu", systemImage: "xmark")
                        .labelStyle(.iconOnly)
                        .frame(minWidth: 44, minHeight: 44)
                }
                .accessibilityFocused($closeFocused)
            }
            .padding(.horizontal, 20)
            ScrollView {
                VStack(alignment: .leading, spacing: 4) {
                    menu
                }
                .padding(.horizontal, 12)
                .padding(.bottom, 20)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
        .frame(width: menuWidth, alignment: .leading)
        .frame(maxHeight: .infinity, alignment: .top)
        .scaleEffect(reduceMotion ? 1 : 0.94 + 0.06 * progress, anchor: .leading)
        .offset(x: reduceMotion ? 0 : -24 * (1 - progress))
        .opacity(progress)
        .accessibilityHidden(!isOpen)
    }

    // MARK: The finger

    private func began() {
        drawerShown = true
        dragging = true
    }

    private func moved(_ translation: CGFloat) {
        let start = isOpen ? menuWidth : 0
        offset = Self.rubberBand(start + translation, limit: menuWidth)
        opensOnRelease = offset > menuWidth / 2
    }

    private func ended(_ translation: CGFloat, _ velocity: CGFloat) {
        let start = isOpen ? menuWidth : 0
        let here = Self.rubberBand(start + translation, limit: menuWidth)
        // Where the finger's speed would carry the screen, with the deceleration of a scroll view (Designing Fluid
        // Interfaces, WWDC 2018): velocity / 1000 * rate / (1 - rate), rate 0.998.
        let projected = here + velocity / 1000 * 0.998 / (1 - 0.998)
        let open = projected > menuWidth / 2
        dragging = false
        opensOnRelease = open
        settle(open: open, velocity: velocity)
        if isOpen != open { isOpen = open }
    }

    /// Carries the screen to open or closed at the finger's speed, with no bounce.
    private func settle(open: Bool, velocity: CGFloat) {
        let target = open ? menuWidth : 0
        let distance = target - offset
        let animation: Animation =
            reduceMotion
            ? .easeOut(duration: 0.2)
            : .interpolatingSpring(duration: 0.38, bounce: 0, initialVelocity: distance == 0 ? 0 : velocity / distance)
        if open { drawerShown = true }
        withAnimation(animation) {
            offset = target
        } completion: {
            if !dragging, offset == 0 { drawerShown = false }
        }
        if open {
            Task {
                try? await Task.sleep(for: .milliseconds(400))
                closeFocused = true
            }
        }
    }

    /// Past either end the screen follows less and less, and goes back when let go.
    private static func rubberBand(_ value: CGFloat, limit: CGFloat) -> CGFloat {
        let give: (CGFloat) -> CGFloat = { over in over * limit * 0.55 / (limit + 0.55 * over) }
        if value > limit { return limit + give(value - limit) }
        if value < 0 { return -give(-value) }
        return value
    }
}

/// A row of the menu: a place, or a sheet that opens as the menu closes.
struct SideMenuRow: View {
    let title: LocalizedStringKey
    let systemImage: String
    var isCurrent = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Label(title, systemImage: systemImage)
                .font(.body.weight(isCurrent ? .semibold : .regular))
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .padding(.horizontal, 8)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .background(isCurrent ? Color(.tertiarySystemFill) : .clear, in: .rect(cornerRadius: 12))
        .accessibilityAddTraits(isCurrent ? .isSelected : [])
    }
}

/// The haptic at the line where letting go changes the outcome. The haptics module plays it; without the module there is none.
private struct MenuFeel: ViewModifier {
    let opensOnRelease: Bool
    let dragging: Bool

    func body(content: Content) -> some View {
        #if MODULE_HAPTICS
        content.haptic(.levelChanged, trigger: opensOnRelease) { _, _ in dragging }
        #else
        content
        #endif
    }
}

/// The system's pan, so the menu can say which gesture wins over a row, the list's scrolling, and the row's own swipe.
private struct MenuPan: UIGestureRecognizerRepresentable {
    static let edge: CGFloat = 28

    let mayOpen: Bool
    let isOpen: Bool
    let began: () -> Void
    let moved: (CGFloat) -> Void
    let ended: (CGFloat, CGFloat) -> Void

    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let pan = UIPanGestureRecognizer()
        pan.delegate = context.coordinator
        pan.maximumNumberOfTouches = 1
        return pan
    }

    func updateUIGestureRecognizer(_ recognizer: UIPanGestureRecognizer, context: Context) {
        context.coordinator.mayOpen = mayOpen
        context.coordinator.isOpen = isOpen
    }

    func handleUIGestureRecognizerAction(_ pan: UIPanGestureRecognizer, context: Context) {
        let sign: CGFloat = pan.view?.effectiveUserInterfaceLayoutDirection == .rightToLeft ? -1 : 1
        let translation = pan.translation(in: pan.view).x * sign
        switch pan.state {
        case .began: began()
        case .changed: moved(translation)
        case .ended: ended(translation, pan.velocity(in: pan.view).x * sign)
        case .cancelled, .failed: ended(translation, 0)
        default: break
        }
    }

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var mayOpen = false
        var isOpen = false
        private var fromEdge = false
        private var start = CGPoint.zero

        func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            guard mayOpen || isOpen, let view = recognizer.view else { return false }
            start = touch.location(in: view)
            let leading = view.effectiveUserInterfaceLayoutDirection == .rightToLeft ? view.bounds.width - start.x : start.x
            fromEdge = !isOpen && leading <= MenuPan.edge
            return true
        }

        func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
            guard let pan = recognizer as? UIPanGestureRecognizer, let view = pan.view else { return false }
            let sign: CGFloat = view.effectiveUserInterfaceLayoutDirection == .rightToLeft ? -1 : 1
            let velocity = pan.velocity(in: view)
            // A drag more down than across scrolls.
            guard abs(velocity.x) > abs(velocity.y) else { return false }
            if isOpen { return true }
            guard velocity.x * sign > 0 else { return false }
            return fromEdge || !Self.isOverRow(view.hitTest(start, with: nil))
        }

        /// Within the edge the row's swipe and the list's scrolling wait for the menu, so the menu wins there.
        func gestureRecognizer(
            _ recognizer: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer
        ) -> Bool {
            fromEdge
        }

        private static func isOverRow(_ view: UIView?) -> Bool {
            guard let view else { return false }
            return sequence(first: view, next: \.superview).contains { $0 is UICollectionViewCell || $0 is UITableViewCell }
        }
    }
}
#endif
