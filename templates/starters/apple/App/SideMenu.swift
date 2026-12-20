#if os(iOS)
import SwiftUI
import UIKit

/// The three-line toolbar button and a swipe toward the trailing side open this menu anywhere on the compact root screen.
/// Apple's Sidebars guidance recommends considering a tab bar first (read 2026-12-16). The app opts into this menu.
struct SideMenuHost<Content: View, Menu: View, Footer: View>: View {
    @Binding var isOpen: Bool
    let mayOpen: Bool
    @ViewBuilder let content: Content
    @ViewBuilder let menu: Menu
    @ViewBuilder let footer: Footer

    @State private var progress: CGFloat = 0
    @State private var screenWidth: CGFloat = 0
    @State private var dragOrigin: CGFloat?
    @State private var drawerShown = false
    @State private var settlement: UUID?
    @State private var presentation = MenuPresentation()
    @State private var opensOnRelease = false
    @AccessibilityFocusState private var closeFocused: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.layoutDirection) private var layoutDirection

    private var menuWidth: CGFloat { min(screenWidth * 0.8, 340) }

    var body: some View {
        content
            .allowsHitTesting(!drawerShown)
            .accessibilityHidden(drawerShown)
            .overlay {
                Color.clear
                    .contentShape(.rect)
                    .onTapGesture { isOpen = false }
                    .accessibilityHidden(true)
                    .modifier(
                        MenuSlide(
                            progress: progress, width: menuWidth, reduceMotion: reduceMotion,
                            presentation: presentation, drawer: drawer)
                    )
                    .allowsHitTesting(drawerShown)
            }
            .onGeometryChange(for: CGFloat.self) {
                $0.size.width
            } action: {
                screenWidth = $0
            }
            .gesture(
                MenuPan(
                    enabled: mayOpen || drawerShown, acceptsEitherDirection: drawerShown,
                    direction: layoutDirection, began: began, moved: moved, ended: ended, cancelled: cancelled)
            )
            .onChange(of: isOpen) { _, open in
                guard dragOrigin == nil, progress != (open ? 1 : 0) else { return }
                settle(open: open, velocity: 0)
            }
            .onChange(of: mayOpen) { _, may in
                guard !may else { return }
                isOpen = false
                if dragOrigin != nil {
                    dragOrigin = nil
                    settle(open: false, velocity: 0)
                }
            }
            .accessibilityAction(.escape) {
                if isOpen { isOpen = false }
            }
            .modifier(MenuFeel(opensOnRelease: opensOnRelease, dragging: dragOrigin != nil))
    }

    private var drawer: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(Product.name)
                    .themeFont(.title2, weight: .bold)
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
            .padding(.horizontal, Theme.gap(20))
            ScrollView {
                VStack(alignment: .leading, spacing: Theme.gap(4)) {
                    menu
                }
                .padding(.horizontal, Theme.gap(12))
            }
            .scrollBounceBehavior(.basedOnSize)
            Divider()
                .padding(.horizontal, Theme.gap(20))
            VStack(alignment: .leading, spacing: Theme.gap(4)) {
                footer
            }
            .padding(.horizontal, Theme.gap(12))
            .padding(.vertical, Theme.gap(8))
        }
        .frame(width: menuWidth, alignment: .leading)
        .frame(maxHeight: .infinity, alignment: .top)
        .background {
            UnevenRoundedRectangle(bottomTrailingRadius: 28, topTrailingRadius: 28)
                .fill(
                    Color(
                        uiColor: UIColor { traits in
                            traits.userInterfaceStyle == .dark ? .secondarySystemBackground : .systemBackground
                        })
                )
                .ignoresSafeArea()
        }
        .accessibilityElement(children: .contain)
        .accessibilityHidden(!isOpen || dragOrigin != nil)
    }

    private func began(_ translation: CGFloat) {
        guard menuWidth > 0 else { return }
        let current = settlement == nil ? progress : presentation.progress
        // When catching a slide, skip the travel UIKit needed to recognize the pan.
        dragOrigin = current - (settlement == nil ? 0 : translation / menuWidth)
        settlement = nil
        closeFocused = false
        drawerShown = true
        moved(translation)
    }

    private func moved(_ translation: CGFloat) {
        guard let dragOrigin, menuWidth > 0 else { return }
        let position = min(max(dragOrigin + translation / menuWidth, 0), 1)
        withTransaction(Transaction(animation: nil)) {
            progress = position
        }
        opensOnRelease = position > 0.5
    }

    private func ended(_ translation: CGFloat, _ velocity: CGFloat) {
        guard dragOrigin != nil, menuWidth > 0 else { return }
        moved(translation)
        let speed = velocity / menuWidth
        // Project the finger's travel over 180 ms, then settle to the nearer end.
        let open = mayOpen && progress + speed * 0.18 > 0.5
        dragOrigin = nil
        isOpen = open
        settle(open: open, velocity: speed)
    }

    private func cancelled() {
        guard dragOrigin != nil else { return }
        dragOrigin = nil
        settle(open: isOpen, velocity: 0)
    }

    private func settle(open: Bool, velocity: CGFloat) {
        let id = UUID()
        let target: CGFloat = open ? 1 : 0
        let distance = target - progress
        let animation: Animation =
            reduceMotion
            ? .easeOut(duration: 0.12)
            : .interpolatingSpring(
                mass: 1, stiffness: pow(2 * .pi / 0.36, 2), damping: 2 * 0.88 * (2 * .pi / 0.36),
                initialVelocity: distance == 0 ? 0 : velocity / distance)
        if settlement == nil { presentation.progress = progress }
        settlement = id
        opensOnRelease = open
        if open { drawerShown = true } else { closeFocused = false }
        withAnimation(animation, completionCriteria: .removed) {
            progress = target
        } completion: {
            guard settlement == id else { return }
            settlement = nil
            drawerShown = open
            closeFocused = open
        }
    }
}

/// The progress SwiftUI last drew, kept outside view state so sampling a frame does not schedule another frame.
private final class MenuPresentation {
    var progress: CGFloat = 0
}

private struct MenuSlide<Drawer: View>: ViewModifier, Animatable {
    var progress: CGFloat
    let width: CGFloat
    let reduceMotion: Bool
    let presentation: MenuPresentation
    let drawer: Drawer
    @Environment(\.colorSchemeContrast) private var contrast

    var animatableData: CGFloat {
        get { progress }
        set {
            progress = min(max(newValue, 0), 1)
            presentation.progress = progress
        }
    }

    func body(content: Content) -> some View {
        content
            .background {
                Color.black.opacity((contrast == .increased ? 0.44 : 0.28) * progress).ignoresSafeArea()
            }
            .overlay(alignment: .leading) {
                // Keep the drawer mounted so its first visible frame can fade in from zero opacity.
                drawer
                    .alignmentGuide(.leading) { dimensions in
                        dimensions[.leading] + (reduceMotion ? 0 : width * (1 - progress))
                    }
                    .opacity(reduceMotion ? progress : min(progress * 2, 1))
            }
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
                .themeFont(.body, weight: isCurrent ? .semibold : .regular)
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .padding(.horizontal, Theme.gap(8))
                .contentShape(.rect)
        }
        .themePlainButton()
        .background(isCurrent ? Color(.tertiarySystemFill) : .clear, in: Theme.shape)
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

/// Give the menu the first decision on the pan so the row gets a leading swipe and the list gets a vertical swipe.
private struct MenuPan: UIGestureRecognizerRepresentable {
    let enabled: Bool
    let acceptsEitherDirection: Bool
    let direction: LayoutDirection
    let began: (CGFloat) -> Void
    let moved: (CGFloat) -> Void
    let ended: (CGFloat, CGFloat) -> Void
    let cancelled: () -> Void

    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let pan = UIPanGestureRecognizer()
        pan.delegate = context.coordinator
        pan.maximumNumberOfTouches = 1
        return pan
    }

    func updateUIGestureRecognizer(_ recognizer: UIPanGestureRecognizer, context: Context) {
        context.coordinator.enabled = enabled
        context.coordinator.acceptsEitherDirection = acceptsEitherDirection
        context.coordinator.sign = direction == .rightToLeft ? -1 : 1
    }

    func handleUIGestureRecognizerAction(_ pan: UIPanGestureRecognizer, context: Context) {
        let sign = context.coordinator.sign
        let translation = pan.translation(in: pan.view).x * sign
        switch pan.state {
        case .began: began(translation)
        case .changed: moved(translation)
        case .ended: ended(translation, pan.velocity(in: pan.view).x * sign)
        case .cancelled, .failed: cancelled()
        default: break
        }
    }

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var enabled = false
        var acceptsEitherDirection = false
        var sign: CGFloat = 1

        func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            enabled
        }

        func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
            guard let pan = recognizer as? UIPanGestureRecognizer else { return false }
            let velocity = pan.velocity(in: pan.view)
            return abs(velocity.x) > abs(velocity.y) && (acceptsEitherDirection || velocity.x * sign > 0)
        }

        // The other recognizer waits for this pan to fail. See Apple's Preferring one gesture over another, read 2026-12-17.
        func gestureRecognizer(
            _ recognizer: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer
        ) -> Bool {
            enabled
        }
    }
}
#endif
