import SwiftUI
import UserNotifications

@main
struct Main: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        WindowGroup {
            ContentView(model: .shared)
        }
    }
}

final class AppDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions options: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        UNUserNotificationCenter.current().delegate = self
        // Up to 0.4 the shared cache held on to replies, token included. One good sweep and the place is clean.
        if !UserDefaults.standard.bool(forKey: "sweptCache") {
            URLCache.shared.removeAllCachedResponses()
            UserDefaults.standard.set(true, forKey: "sweptCache")
        }
        return true
    }

    func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken token: Data) {
        Task { await AppModel.shared.received(deviceToken: token) }
    }

    func application(_ application: UIApplication, didFailToRegisterForRemoteNotificationsWithError error: Error) {
        AppModel.shared.registrationFailed(error)
    }

    /// Without this, iOS says nothing about a push that lands while the app is open.
    func userNotificationCenter(
        _ center: UNUserNotificationCenter, willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        return [.banner, .list, .sound]
    }

    /// An alert was tapped. The extension left the message's details on it.
    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        let content = response.notification.request.content
        guard let id = content.userInfo["id"] as? Int, let app = content.userInfo["appid"] as? Int,
              // The catch-up note stands in for a crowd (iPush sends it as app 0). Open the list and let them all in.
              app > 0
        else { return }
        let message = Message(id: id, appid: app, title: content.title, message: content.body)
        await AppModel.shared.open(message)
    }
}
