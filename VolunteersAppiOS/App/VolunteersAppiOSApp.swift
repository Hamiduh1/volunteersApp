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

        registerPushNotificationCategories()

        VoipPushRegistryCoordinator.shared.startIfAvailable()

        var authOptions: UNAuthorizationOptions = [.alert, .badge, .sound]
        if #available(iOS 15.0, *) {
            authOptions.insert(.timeSensitive)
        }

        // Request notification permissions and APNS token so FCM can issue a token.
        UNUserNotificationCenter.current().requestAuthorization(options: authOptions) { granted, error in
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
        #if DEBUG
        print("FCM token refreshed (\(fcmToken.prefix(8))…)")
        #endif
        NotificationCenter.default.post(
            name: .fcmTokenUpdated,
            object: nil,
            userInfo: ["token": fcmToken]
        )
    }

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        let userInfo = notification.request.content.userInfo
        let flat = Self.flattenedPushStringFields(userInfo)
        let type = (flat["type"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()

        if type == "incoming_call" {
            IncomingPushDispatchCoordinator.handleRemotePayload(userInfo, completion: nil)
            // CallKit supplies ring UX; suppress the duplicate FCM banner while the app is foregrounded.
            completionHandler([])
            return
        }

        if type == "chat_message" {
            ChatSoundEffects.shared.playIncomingMessageBeep()
        }

        completionHandler([.banner, .list, .sound, .badge])
    }

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        defer { completionHandler() }

        let action = response.actionIdentifier
        if action == UNNotificationDismissActionIdentifier {
            return
        }
        let userInfo = response.notification.request.content.userInfo
        var merged: [AnyHashable: Any] = userInfo
        merged["actionIdentifier"] = action

        let flat = Self.flattenedPushStringFields(userInfo)
        let type = (flat["type"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        switch type {
        case "incoming_call":
            IncomingPushDispatchCoordinator.handleRemotePayload(userInfo, completion: nil)
        case "chat_message":
            ChatSoundEffects.shared.playIncomingMessageBeep()
            NotificationCenter.default.post(
                name: .chatMessageOpenRequested,
                object: nil,
                userInfo: merged
            )
        case "livestream":
            NotificationCenter.default.post(
                name: .liveSessionOpenRequested,
                object: nil,
                userInfo: merged
            )
        case "jokespost":
            NotificationCenter.default.post(
                name: .liveSessionOpenRequested,
                object: nil,
                userInfo: merged
            )
        case _ where DatingPushRoute.isDatingType(type):
            NotificationCenter.default.post(
                name: .datingHubOpenRequested,
                object: nil,
                userInfo: merged
            )
        default:
            break
        }
    }

    func application(
        _ application: UIApplication,
        didReceiveRemoteNotification userInfo: [AnyHashable: Any],
        fetchCompletionHandler completionHandler: @escaping (UIBackgroundFetchResult) -> Void
    ) {
        let flat = VolunteersAppDelegate.flattenedPushStringFields(userInfo)
        let type = (flat["type"] ?? "").lowercased()
        guard type == "incoming_call" || type.hasPrefix("call_") || type == "chat_message" else {
            completionHandler(.noData)
            return
        }

        // Keep the process alive long enough to report CallKit (native ringtone) while
        // locked / backgrounded. Alert-only notifications do not ring without this path.
        var backgroundTaskId = UIBackgroundTaskIdentifier.invalid
        backgroundTaskId = application.beginBackgroundTask(withName: "IncomingCallPush") {
            if backgroundTaskId != .invalid {
                application.endBackgroundTask(backgroundTaskId)
                backgroundTaskId = .invalid
            }
        }

        IncomingPushDispatchCoordinator.handleRemotePayload(userInfo) {
            completionHandler(.newData)
            if backgroundTaskId != .invalid {
                application.endBackgroundTask(backgroundTaskId)
                backgroundTaskId = .invalid
            }
        }
    }

    private func registerPushNotificationCategories() {
        let open = UNNotificationAction(
            identifier: "OPEN_CALL",
            title: "Open",
            options: [.foreground]
        )
        let incomingCall = UNNotificationCategory(
            identifier: "INCOMING_CALL",
            actions: [open],
            intentIdentifiers: [],
            options: [.customDismissAction]
        )

        let openChat = UNNotificationAction(
            identifier: "OPEN_CHAT",
            title: "Open",
            options: [.foreground]
        )
        let newChatMessage = UNNotificationCategory(
            identifier: "NEW_CHAT_MESSAGE",
            actions: [openChat],
            intentIdentifiers: [],
            options: []
        )

        UNUserNotificationCenter.current().setNotificationCategories([incomingCall, newChatMessage])
    }

    /// Mirrors FCM `data` keys flattened onto the notification `userInfo` (plus optional nested `data` map).
    static func flattenedPushStringFields(_ userInfo: [AnyHashable: Any]) -> [String: String] {
        IncomingPushDispatchCoordinator.flattenedStringFields(userInfo)
    }
}
 
@main
struct VolunteersAppiOSApp: App {
    private enum AppCheckBootstrapMode: String {
        case disabled = "disabled"
        case debug = "debug"
        case appAttest = "app_attest"
        case deviceCheck = "device_check"
    }

    @UIApplicationDelegateAdaptor(VolunteersAppDelegate.self) private var appDelegate
    @StateObject private var session = SessionManager()
    @StateObject private var deepLinkManager = DeepLinkManager()
    @StateObject private var incomingCallRouter = IncomingCallPushRouter()
    @StateObject private var liveSessionPushRouter = LiveSessionPushRouter()
    @Environment(\.scenePhase) private var scenePhase

    init() {
        let appCheckMode = configureAppCheckProvider()
        FirebaseApp.configure()
        logAppCheckBootstrap(mode: appCheckMode)
        StripePaymentsService.shared.bootstrap()
    }

    private func configureAppCheckProvider() -> AppCheckBootstrapMode {
        #if DEBUG
        let env = ProcessInfo.processInfo.environment
        // When Firebase App Check enforcement is on, invalid/missing tokens surface as
        // Firestore/Storage PERMISSION_DENIED before rules run. Skip installing a provider
        // only if your project has enforcement disabled (local/emulator).
        if env["DISABLE_APPCHECK"] == "1" {
            return .disabled
        }
        clearStaleAppCheckDebugEnvironment()
        #if targetEnvironment(simulator)
        // Use the Firebase debug provider in local simulator builds and register the token
        // printed by the SDK once under Firebase Console → App Check → iOS app → Manage debug tokens.
        AppCheck.setAppCheckProviderFactory(AppCheckDebugProviderFactory())
        return .debug
        #else
        // Use the Firebase debug provider in local device builds as well so development
        // sign-in is not blocked by App Attest/backend attestation drift. TestFlight and
        // App Store builds still use the production attestation path below.
        AppCheck.setAppCheckProviderFactory(AppCheckDebugProviderFactory())
        return .debug
        #endif
        #else
        if #available(iOS 14.0, *) {
            AppCheck.setAppCheckProviderFactory(AppAttestBackedProviderFactory())
            return .appAttest
        } else {
            AppCheck.setAppCheckProviderFactory(DeviceCheckProviderFactory())
            return .deviceCheck
        }
        #endif
    }

    private func logAppCheckBootstrap(mode: AppCheckBootstrapMode) {
        #if DEBUG
        let options = FirebaseApp.app()?.options
        let tokenPreview: String
        if mode == .debug {
            let configuredToken = runtimeEnvironmentValue(named: "FIRAAppCheckDebugToken")?
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if let configuredToken, !configuredToken.isEmpty {
                tokenPreview = "\(configuredToken.prefix(8))...\(configuredToken.suffix(6))"
            } else {
                tokenPreview = "generated by Firebase SDK"
            }
        } else {
            tokenPreview = "not used"
        }
        print(
            """
            App Check bootstrap:
            - mode: \(mode.rawValue)
            - bundle id: \(Bundle.main.bundleIdentifier ?? "nil")
            - firebase project: \(options?.projectID ?? "nil")
            - firebase app id: \(options?.googleAppID ?? "nil")
            - debug token: \(tokenPreview)
            """
        )
        #endif
    }

    private func clearStaleAppCheckDebugEnvironment() {
        unsetenv("FIRAAppCheckDebugToken")
    }

    private func runtimeEnvironmentValue(named name: String) -> String? {
        guard let value = getenv(name) else { return nil }
        let stringValue = String(cString: value).trimmingCharacters(in: .whitespacesAndNewlines)
        return stringValue.isEmpty ? nil : stringValue
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(session)
                .environmentObject(deepLinkManager)
                .environmentObject(incomingCallRouter)
                .environmentObject(liveSessionPushRouter)
                .onAppear {
                    liveSessionPushRouter.bind(deepLinkManager: deepLinkManager)
                }
                .onChange(of: scenePhase) { _, phase in
                    session.updatePresence(from: phase)
                    if phase == .active {
                        Task {
                            await session.ensureRealtimeSocialInboxReady()
                        }
                    }
                }
                .onOpenURL { url in
                    if deepLinkManager.handleStripeConnectOnboarding(url: url) {
                        return
                    }
                    if StripeAPI.handleURLCallback(with: url) {
                        return
                    }
                    deepLinkManager.handle(url: url)
                }
                .onContinueUserActivity(NSUserActivityTypeBrowsingWeb) { userActivity in
                    guard let url = userActivity.webpageURL else { return }
                    if deepLinkManager.handleStripeConnectOnboarding(url: url) {
                        return
                    }
                    if StripeAPI.handleURLCallback(with: url) {
                        return
                    }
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
