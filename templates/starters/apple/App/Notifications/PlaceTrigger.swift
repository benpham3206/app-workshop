#if MODULE_NOTIFICATIONS
#if SENSORS && os(iOS)
import CoreLocation
import UserNotifications

/// A notification on arriving at or leaving one place the person set.
///
/// It exists only in an app whose `product.json` names the location sensor, which brings the purpose string the permission
/// prompt shows. The place is saved as numbers in `Store.notifications`, which Erase Everything and Export Your Data cover.
/// Apple's UNLocationNotificationTrigger page says the app needs permission to use location: asking happens when the person
/// taps Use My Current Location, never at launch. Without it, the place stays unset and everything else keeps working.
enum PlaceTrigger {
    static let radius: CLLocationDistance = 150

    static func requests(for place: [Double]) -> [UNNotificationRequest] {
        guard place.count == 3 else { return [] }
        let region = CLCircularRegion(
            center: CLLocationCoordinate2D(latitude: place[0], longitude: place[1]), radius: place[2], identifier: "place")
        region.notifyOnEntry = true
        region.notifyOnExit = true
        let content = UNMutableNotificationContent()
        content.title = Product.name
        content.body = String(localized: "You are at the place you set.")
        content.userInfo = ["kind": "place", "standing": true]
        return [
            UNNotificationRequest(
                identifier: "place", content: content, trigger: UNLocationNotificationTrigger(region: region, repeats: true))
        ]
    }

    /// Where the person is now, as latitude, longitude, and radius, or nil when location is off, denied, or not found.
    static func here() async -> [Double]? {
        let session = CLServiceSession(authorization: .whenInUse)
        defer { session.invalidate() }
        do {
            for try await update in CLLocationUpdate.liveUpdates() {
                if update.authorizationDenied || update.authorizationDeniedGlobally || update.authorizationRestricted { return nil }
                if let location = update.location {
                    return [location.coordinate.latitude, location.coordinate.longitude, radius]
                }
            }
        } catch {
            return nil
        }
        return nil
    }
}
#endif
#endif
