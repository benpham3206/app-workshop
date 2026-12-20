import SwiftUI

extension View {
    /// Gives the Mac app's window its translucent background, in a product that has one.
    func translucentWindow() -> some View {
        #if os(macOS)
        modifier(TranslucentWindow())
        #else
        self
        #endif
    }

    /// Stops a list or a form from painting its own background over that window.
    func showingTheWindow() -> some View {
        #if os(macOS)
        scrollContentBackground(Product.translucentWindow ? .hidden : .automatic)
        #else
        self
        #endif
    }
}

#if os(macOS)
/// Lets the desktop show softly through the Mac app's window, in a product that turns on `translucent_window` in
/// `product.json`. The person can turn it off in Settings. Reduce Transparency and Increase Contrast keep the window
/// solid whatever the switch says.
///
/// The material is the window's own background. Apple says materials are "partially transparent, like frosted glass,
/// allowing color from the desktop to shine through" (Tailor macOS windows with SwiftUI, WWDC24, read 2026-12-20). The
/// window turns solid as its ordinary color fades in over the material, so the change is never a jump.
struct TranslucentWindow: ViewModifier {
    @AppStorage(Store.Key.translucentWindow) private var isOn = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast

    private var isSolid: Bool { !isOn || reduceTransparency || contrast == .increased }

    func body(content: Content) -> some View {
        if Product.translucentWindow {
            content
                .background {
                    Color(nsColor: .windowBackgroundColor)
                        .opacity(isSolid ? 1 : 0)
                        .ignoresSafeArea()
                        .animation(Theme.animation(reduceMotion: reduceMotion), value: isSolid)
                }
                .containerBackground(Theme.windowMaterial, for: .window)
        } else {
            content
        }
    }
}

/// The person's choice, on by default, in the Settings window of a product that has the translucent window.
struct WindowSection: View {
    @AppStorage(Store.Key.translucentWindow) private var isOn = true

    var body: some View {
        Section {
            Toggle("Translucent Window", isOn: $isOn)
        } header: {
            Text("Window")
        } footer: {
            Text("The desktop shows softly through the window. With Reduce Transparency or Increase Contrast on, the window stays solid.")
        }
    }
}
#endif
