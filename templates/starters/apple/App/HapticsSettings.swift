#if MODULE_HAPTICS
import SwiftUI
#if os(iOS)
import UIKit
#endif

/// The one setting of the module: how strongly the app plays haptics. A person who wants none sets it to Off and the
/// app works the same, since a haptic only repeats a change the screen already shows.
///
/// `AppMain.swift` reads the saved value and puts it in the environment as `hapticStrength`, so every `.haptic` in the
/// app follows it, the starter's own two results included. It scales an impact and the app's own patterns. The other
/// system haptics have no strength in SwiftUI, so for them it is on or off.
struct HapticsSection: View {
    @AppStorage(Store.Key.hapticsStrength) private var strength = 1.0
    /// Counts the times the person let go of the slider, so each one plays a haptic at the new strength.
    @State private var tries = 0
    #if DEBUG
    @State private var showsGallery = false
    #endif

    var body: some View {
        Section {
            Slider(value: $strength, in: 0...1) {
                Text("Haptic Strength")
            } minimumValueLabel: {
                Text("Off")
            } maximumValueLabel: {
                Text("Full")
            } onEditingChanged: { editing in
                if !editing { tries += 1 }
            }
            .accessibilityValue(strength > 0 ? Text(strength, format: .percent) : Text("Off"))
            // The module's own feel: a tick at each quarter, a texture under the thumb, and a soft stop at each end.
            .hapticSlider(value: strength, in: 0...1, ticks: 4)
            .haptic(.bumped, trigger: tries)
            #if DEBUG
            // A builder's tool. A Release build has no gallery.
            Button {
                showsGallery = true
            } label: {
                Label {
                    Text(verbatim: "Haptics Gallery")
                } icon: {
                    Image(systemName: "hand.tap")
                }
            }
            // On the button and not on the section: SwiftUI gives a section's modifiers to each of its rows, so two rows
            // opened the gallery and one of them closed it again.
            .sheet(isPresented: $showsGallery) { HapticsGallery() }
            #endif
        } header: {
            Text("Haptics")
        } footer: {
            Text(HapticDevice.current.note)
        }
    }
}

/// What this device can play, in words a person reads under the setting.
enum HapticDevice {
    case phone, pad, mac

    @MainActor static var current: HapticDevice {
        #if os(iOS)
        UIDevice.current.userInterfaceIdiom == .pad ? .pad : .phone
        #elseif os(macOS)
        .mac
        #else
        .phone
        #endif
    }

    /// The line under the setting. An iPad has no haptic motor (Apple's Core Haptics page, read 2026-12-15). A Force
    /// Touch trackpad plays no feedback unless a finger is on it (the AppKit header for `NSHapticFeedbackPerformer`).
    var note: LocalizedStringResource {
        switch self {
        case .phone: "How strongly the app plays haptics. The system's Haptics setting still applies."
        case .pad: "This iPad has no haptic motor. Only an accessory that plays haptics, such as an Apple Pencil Pro, can answer."
        case .mac: "A Mac plays haptics on a Force Touch trackpad, and only while a finger is on it."
        }
    }
}
#endif
