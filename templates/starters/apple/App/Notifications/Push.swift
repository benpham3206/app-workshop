#if MODULE_NOTIFICATIONS
#if MODULE_NOTIFICATIONS_APNS
import SwiftUI
import UserNotifications
import os

#if os(iOS)
import UIKit
#elseif os(macOS)
import AppKit
#endif

/// Remote notifications through your own APNs provider: register, keep the token fresh, and answer a silent push.
///
/// No server is built here. The README of the `notifications` module says what one needs. `scripts/push.sh` sends a test push to
/// the simulator or through Apple's service with a key you hold, so the app can be tried without one.
///
/// Apple's "Registering your app with APNs" (read 2026-12-12) asks an app to register at every launch, since the token can
/// change. This registers each time the window comes forward. Registering shows no prompt; the alert prompt is the
/// switch on the notifications screen. The app needs the Push Notifications capability, which needs the paid Apple
/// Developer Program. Without it registration fails, the screen says so, and local notifications go on working.
@Observable
final class Push {
    static let shared = Push()

    enum State: Equatable {
        case notRegistered, registered, failed
    }

    private(set) var state = State.notRegistered
    private let defaults: UserDefaults
    private static let log = Logger(subsystem: Bundle.main.bundleIdentifier ?? "app", category: "push")

    /// Gives the token to your server. It runs once for each new token, and again after a failure. Write what your server asks for.
    @ObservationIgnored var send: (String) async -> Bool = { _ in true }

    /// Refreshes what a silent push means for your app, such as fetching new results. Returns whether it found any.
    @ObservationIgnored var refresh: ([String: String]) async -> Bool = { _ in false }

    init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    func register() {
        #if os(iOS)
        UIApplication.shared.registerForRemoteNotifications()
        #elseif os(macOS)
        NSApplication.shared.registerForRemoteNotifications()
        #endif
    }

    /// The token arrived, at launch or after it changed. The same token twice sends nothing.
    func received(token data: Data) async {
        let token = Self.hex(data)
        state = .registered
        guard token != defaults.string(forKey: Store.Key.noticesToken) else { return }
        // The token is kept only after the server has it, so a failed send is tried again at the next launch.
        if await send(token) { defaults.set(token, forKey: Store.Key.noticesToken) }
    }

    func failed(_ error: any Error) {
        Self.log.error("Register for remote notifications failed. \(error.localizedDescription, privacy: .private)")
        state = .failed
    }

    static func hex(_ token: Data) -> String { token.map { ($0 < 16 ? "0" : "") + String($0, radix: 16) }.joined() }
}

#if os(iOS)
/// The system's calls for a token and a silent push. A silent push needs `remote-notification` under Background Modes.
final class PushDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
        Task { await Push.shared.received(token: deviceToken) }
    }

    func application(_ application: UIApplication, didFailToRegisterForRemoteNotificationsWithError error: any Error) {
        Push.shared.failed(error)
    }

    func application(_ application: UIApplication, didReceiveRemoteNotification userInfo: [AnyHashable: Any]) async
        -> UIBackgroundFetchResult
    {
        let found = await Push.shared.refresh(PushDelegate.words(userInfo))
        return found ? .newData : .noData
    }

    /// The payload's text values, which cross to the main actor.
    static func words(_ userInfo: [AnyHashable: Any]) -> [String: String] {
        userInfo.reduce(into: [:]) { if let key = $1.key as? String, let value = $1.value as? String { $0[key] = value } }
    }
}
#elseif os(macOS)
final class PushDelegate: NSObject, NSApplicationDelegate {
    func application(_ application: NSApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
        Task { await Push.shared.received(token: deviceToken) }
    }

    func application(_ application: NSApplication, didFailToRegisterForRemoteNotificationsWithError error: any Error) {
        Push.shared.failed(error)
    }

    func application(_ application: NSApplication, didReceiveRemoteNotification userInfo: [String: Any]) {
        let words = userInfo.reduce(into: [String: String]()) { if let value = $1.value as? String { $0[$1.key] = value } }
        Task { _ = await Push.shared.refresh(words) }
    }
}
#endif
#endif
#endif
