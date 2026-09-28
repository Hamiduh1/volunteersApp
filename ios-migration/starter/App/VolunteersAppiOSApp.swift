import SwiftUI
import FirebaseCore
import FirebaseAppCheck
import FirebaseMessaging
import UIKit
import UserNotifications
import StripePayments

final class VolunteersAppDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate, MessagingDelegate {
    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        UNUserNotificationCenter.current().delegate = self
        Messaging.messaging().delegate = self
        Messaging.messaging().isAutoInitEnabled = true

        // Request notification permissions and APNS token so FCM can issue a token.
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .badge, .sound]) { granted, error in
            if let error {
                print("Notifications authorization error: \(error.localizedDescription)")
            }
            DispatchQueue.main.async {
                application.registerForRemoteNotifications()
            }
            if !granted {
                print("Notifications permission not granted. Push token may be unavailable.")
            }
        }
        return true
    }

    func application(
        _ application: UIApplication,
        didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data
    ) {
        Messaging.messaging().apnsToken = deviceToken
    }

    func application(
        _ application: UIApplication,
        didFailToRegisterForRemoteNotificationsWithError error: Error
    ) {
        print("Failed to register for APNS: \(error.localizedDescription)")
    }

    func messaging(_ messaging: Messaging, didReceiveRegistrationToken fcmToken: String?) {
        guard let fcmToken, !fcmToken.isEmpty else { return }
        print("FCM token: \(fcmToken)")
        NotificationCenter.default.post(
            name: Notification.Name("FCMTokenUpdated"),
            object: nil,
            userInfo: ["token": fcmToken]
        )
    }

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner, .list, .sound, .badge])
    }

    func application(
        _ application: UIApplication,
        didReceiveRemoteNotification userInfo: [AnyHashable: Any],
        fetchCompletionHandler completionHandler: @escaping (UIBackgroundFetchResult) -> Void
    ) {
        completionHandler(.newData)
    }
}
 
@main
struct VolunteersAppiOSApp: App {
    @UIApplicationDelegateAdaptor(VolunteersAppDelegate.self) private var appDelegate
    @StateObject private var session = SessionManager()
    @StateObject private var deepLinkManager = DeepLinkManager()

    init() {
        configureAppCheckProvider()
        FirebaseApp.configure()
        StripePaymentsService.shared.bootstrap()
    }

    private func configureAppCheckProvider() {
        #if DEBUG
        let env = ProcessInfo.processInfo.environment
        // When Firebase App Check enforcement is on, invalid/missing tokens surface as
        // Firestore/Storage PERMISSION_DENIED before rules run. Skip installing a provider
        // only if your project has enforcement disabled (local/emulator).
        if env["DISABLE_APPCHECK"] == "1" {
            return
        }
        #if targetEnvironment(simulator)
        // App Attest is unreliable on Simulator; use the debug provider and register the
        // printed token once under Firebase Console → App Check → iOS app → Manage debug tokens.
        AppCheck.setAppCheckProviderFactory(AppCheckDebugProviderFactory())
        #else
        let useDebugProvider = env["USE_APPCHECK_DEBUG_PROVIDER"] == "1"
            || env["FIRAAppCheckDebugToken"]?.isEmpty == false
        if useDebugProvider {
            AppCheck.setAppCheckProviderFactory(AppCheckDebugProviderFactory())
        } else if #available(iOS 14.0, *) {
            AppCheck.setAppCheckProviderFactory(AppAttestBackedProviderFactory())
        } else {
            AppCheck.setAppCheckProviderFactory(DeviceCheckProviderFactory())
        }
        #endif
        #else
        if #available(iOS 14.0, *) {
            AppCheck.setAppCheckProviderFactory(AppAttestBackedProviderFactory())
        } else {
            AppCheck.setAppCheckProviderFactory(DeviceCheckProviderFactory())
        }
        #endif
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(session)
                .environmentObject(deepLinkManager)
                .onOpenURL { url in
                    deepLinkManager.handle(url: url)
                }
                .onContinueUserActivity(NSUserActivityTypeBrowsingWeb) { userActivity in
                    guard let url = userActivity.webpageURL else { return }
                    deepLinkManager.handle(url: url)
                }
        }
    }
}

private final class AppAttestBackedProviderFactory: NSObject, AppCheckProviderFactory {
    func createProvider(with app: FirebaseApp) -> AppCheckProvider? {
        if #available(iOS 14.0, *) {
            return AppAttestProvider(app: app)
        }
        return DeviceCheckProviderFactory().createProvider(with: app)
    }
}
