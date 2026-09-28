import Foundation
import Combine

@MainActor
final class PrivacyPolicyViewModel: ObservableObject {
    @Published private(set) var record: AppConfigTextRecord?
    @Published var isLoading = false
    @Published var noticeMessage: String?
    @Published var errorMessage: String?

    private let repository = AppConfigRepository()
    let publicPrivacyPolicyURLString = "https://volunteersapp-968b2.web.app/privacy.html"
    let deleteAccountURLString = "mailto:support@softsolutionstech.com?subject=Account%20Deletion%20Request"
    let deleteAccountContact = "support@softsolutionstech.com"
    let supportEmail = "support@softsolutionstech.com"

    var publicPrivacyPolicyURL: URL? {
        URL(string: publicPrivacyPolicyURLString)
    }

    var deleteAccountURL: URL? {
        URL(string: deleteAccountURLString)
    }

    func refresh() async {
        isLoading = true
        errorMessage = nil
        noticeMessage = nil
        defer { isLoading = false }

        do {
            let fetched = try await repository.fetchPrivacyPolicy()
            if (fetched.content ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                record = Self.defaultPrivacyPolicyRecord()
                noticeMessage = "Using in-app privacy template until cloud content is available."
            } else {
                record = fetched
            }
        } catch {
            record = Self.defaultPrivacyPolicyRecord()
            noticeMessage = "Cloud privacy policy is unavailable. Using in-app template."
            errorMessage = nil
        }
    }

    private static func defaultPrivacyPolicyRecord() -> AppConfigTextRecord {
        AppConfigTextRecord(
            title: "Privacy Policy",
            content: """
            Volunteers App collects the information needed to provide account access, messaging, community activity, events, wallet tools, and role-based support.
            Profile information, activity records, uploaded media, and transaction metadata are used to operate the app, improve safety, and respond to support requests.
            When enabled by you, the app may use notifications for alerts, location for nearby marketplace activity, and camera or microphone access for live sessions and media sharing.
            Payments, messaging, analytics, storage, and live infrastructure may be supported by secure third-party services that help deliver core app functionality.
            We do not sell personal information, and users can request updates or deletion of profile data by contacting support@softsolutionstech.com.
            """,
            updatedAt: nil
        )
    }
}
