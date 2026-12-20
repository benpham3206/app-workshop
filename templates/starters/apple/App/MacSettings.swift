#if os(macOS)
import SwiftUI

/// The Settings window on Mac, in panes that the window's toolbar switches between, as the Mac's own apps keep them.
/// Apple's Settings page (read 2026-12-20): "Use a tab view to organize a settings window that has multiple panes."
/// An app with one pane's worth of settings shows them as one form, with no tabs.
struct MacSettings: View {
    var body: some View {
        if Self.hasGeneral {
            TabView {
                Tab("General", systemImage: "gearshape") { pane { general } }
                #if MODULE_NOTIFICATIONS
                Tab("Notifications", systemImage: "bell.badge") { pane { NoticesSection() } }
                #endif
                #if MODULE_COMMERCE_STOREKIT2
                Tab("Purchases", systemImage: "creditcard") { pane { PurchasesSection() } }
                #endif
                Tab("Privacy", systemImage: "hand.raised") { pane { privacy } }
            }
            .frame(width: 560)
        } else {
            pane {
                #if MODULE_NOTIFICATIONS
                NoticesSection()
                #endif
                #if MODULE_COMMERCE_STOREKIT2
                PurchasesSection()
                #endif
                privacy
            }
            .frame(width: 560)
        }
    }

    /// Whether the app has anything for a General pane.
    private static var hasGeneral: Bool {
        #if MODULE_FIRST_RUN || MODULE_MASCOT || MODULE_HAPTICS || MODULE_REVIEW || MODULE_SHORTCUTS
        true
        #else
        Product.translucentWindow || !Product.acknowledgements.isEmpty
        #endif
    }

    private func pane(@ViewBuilder _ content: () -> some View) -> some View {
        Form { content() }
            .formStyle(.grouped)
            .themeForm()
            .frame(minHeight: 280)
    }

    @ViewBuilder
    private var general: some View {
        #if MODULE_FIRST_RUN
        FirstRunSettings()
        #endif
        #if MODULE_MASCOT
        MascotSection()
        #endif
        #if MODULE_HAPTICS
        HapticsSection()
        #endif
        #if MODULE_REVIEW
        ReviewSection()
        #endif
        #if MODULE_SHORTCUTS
        StartShortcut()
        #endif
        if Product.translucentWindow { WindowSection() }
        AcknowledgementsEntry()
    }

    /// What the app reads and keeps, and the way to take it out or erase it.
    @ViewBuilder
    private var privacy: some View {
        #if SENSORS
        SensorsSection()
        #endif
        #if MODULE_APP_INTENTS
        SearchIndexSection()
        #endif
        #if MODULE_WIDGETS
        GlanceSection()
        #endif
        CrashReportsSection()
        YourDataSection()
    }
}
#endif
