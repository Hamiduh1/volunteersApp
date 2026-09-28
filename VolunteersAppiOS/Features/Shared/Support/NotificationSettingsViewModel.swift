import Foundation
import Combine
import UserNotifications

struct SocialInboxPushDiagnostics: Equatable {
    struct Server: Equatable {
        let iosBundleId: String?
        let apnsVoipReady: Bool
        let apnsSandbox: Bool
        let customCallSound: String
        let customMessageSound: String
    }

    struct Device: Equatable {
        let hasFcmToken: Bool
        let hasApnsVoipToken: Bool
        let apnsVoipUsesSandbox: Bool
    }

    let server: Server
    let device: Device
    let hints: [String]
    let systemNotificationsAuthorized: Bool
}

@MainActor
final class NotificationSettingsViewModel: ObservableObject {
    @Published private(set) var settings: NotificationSettingsRecord?
    @Published var isLoading = false
    @Published private(set) var updatingFields: Set<String> = []
    @Published var errorMessage: String?
    @Published var statusMessage: String?
    @Published private(set) var pushDiagnostics: SocialInboxPushDiagnostics?
    @Published private(set) var isCheckingPushSetup = false

    private let uid: String
    private let repository = AlertsRepository()

    init(uid: String) {
        self.uid = uid
    }

    func refresh() async {
        isLoading = true
        errorMessage = nil
        statusMessage = nil
        defer { isLoading = false }

        do {
            settings = try await repository.fetchNotificationSettings(uid: uid)
        } catch {
            errorMessage = AppErrorMapper.message(from: error)
            if settings == nil {
                settings = NotificationSettingsRecord()
            }
        }
    }

    func checkPushSetup() async {
        guard !isCheckingPushSetup else { return }
        isCheckingPushSetup = true
        errorMessage = nil
        defer { isCheckingPushSetup = false }

        let systemAuthorized = await Self.currentNotificationAuthorizationGranted()
        await PushTokenRefreshService.republishCurrentPushTokens()
        // Brief pause so sign-in token upload can finish before we read server state.
        try? await Task.sleep(nanoseconds: 600_000_000)

        do {
            let payload = try await FunctionsService.shared.callMap(
                function: .getSocialInboxPushDiagnostics,
                requiresAppCheck: true
            )
            pushDiagnostics = Self.parsePushDiagnostics(payload, systemAuthorized: systemAuthorized)
            statusMessage = "Push setup checked."
        } catch {
            errorMessage = AppErrorMapper.message(from: error)
        }
    }

    private static func currentNotificationAuthorizationGranted() async -> Bool {
        await withCheckedContinuation { continuation in
            UNUserNotificationCenter.current().getNotificationSettings { settings in
                let ok: Bool
                switch settings.authorizationStatus {
                case .authorized, .provisional, .ephemeral:
                    ok = true
                default:
                    ok = false
                }
                continuation.resume(returning: ok)
            }
        }
    }

    private static func parsePushDiagnostics(
        _ payload: [String: Any],
        systemAuthorized: Bool
    ) -> SocialInboxPushDiagnostics? {
        guard let serverDict = payload["server"] as? [String: Any],
              let deviceDict = payload["device"] as? [String: Any] else {
            return nil
        }

        let hints = (payload["hints"] as? [String]) ?? []
        return SocialInboxPushDiagnostics(
            server: .init(
                iosBundleId: serverDict["iosBundleId"] as? String,
                apnsVoipReady: serverDict["apnsVoipReady"] as? Bool ?? false,
                apnsSandbox: serverDict["apnsSandbox"] as? Bool ?? false,
                customCallSound: serverDict["customCallSound"] as? String ?? "System Default (CallKit)",
                customMessageSound: serverDict["customMessageSound"] as? String ?? "MessageBeep.caf"
            ),
            device: .init(
                hasFcmToken: deviceDict["hasFcmToken"] as? Bool ?? false,
                hasApnsVoipToken: deviceDict["hasApnsVoipToken"] as? Bool ?? false,
                apnsVoipUsesSandbox: deviceDict["apnsVoipUsesSandbox"] as? Bool ?? PushTokenEnvironment.voipUsesSandbox
            ),
            hints: hints,
            systemNotificationsAuthorized: systemAuthorized
        )
    }

    func toggle(_ field: NotificationSettingField, enabled: Bool) async {
        guard var current = settings else { return }
        let fieldKey = field.rawValue
        guard !updatingFields.contains(fieldKey) else { return }
        updatingFields.insert(fieldKey)
        defer { updatingFields.remove(fieldKey) }

        current.set(field, enabled: enabled)
        settings = current

        do {
            try await repository.updateNotificationSetting(uid: uid, field: field, enabled: enabled)
            statusMessage = "\(field.title) updated."
        } catch {
            current.set(field, enabled: !enabled)
            settings = current
            errorMessage = AppErrorMapper.message(from: error)
        }
    }
}
