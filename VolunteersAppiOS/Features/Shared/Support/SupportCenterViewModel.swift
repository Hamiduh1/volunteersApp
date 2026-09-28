import Foundation
import Combine

@MainActor
final class SupportCenterViewModel: ObservableObject {
    @Published private(set) var items: [SupportItemRecord] = []
    @Published var isLoading = false
    @Published var statusMessage: String?
    @Published var errorMessage: String?

    private let repository = AppConfigRepository()
    private let canonicalSupportPhone = "(614) 380-8065"
    private let canonicalSupportEmail = "support@softsolutionstech.com"
    private let canonicalSupportWebsite = "https://softsolutionstech.com"
    private let canonicalDeleteAccountURL = "mailto:support@softsolutionstech.com?subject=Account%20Deletion%20Request"

    var supportEmail: String { canonicalSupportEmail }
    var supportWebsite: String { canonicalSupportWebsite }
    var deleteAccountURLString: String { canonicalDeleteAccountURL }

    var supportWebsiteURL: URL? {
        URL(string: canonicalSupportWebsite)
    }

    var supportEmailURL: URL? {
        URL(string: "mailto:\(canonicalSupportEmail)")
    }

    var deleteAccountURL: URL? {
        URL(string: canonicalDeleteAccountURL)
    }

    func refresh() async {
        isLoading = true
        errorMessage = nil
        statusMessage = nil
        defer { isLoading = false }

        do {
            let fetched = try await repository.fetchGeneralSupportItems()
            let filtered = fetched.filter { $0.isActive ?? true }
            if filtered.isEmpty {
                items = defaultSupportItems()
                statusMessage = "Using in-app support defaults until cloud support items are configured."
            } else {
                items = ensureCoreSupportItems(in: normalizedSupportItems(filtered))
            }
        } catch {
            items = defaultSupportItems()
            statusMessage = "Cloud support items are unavailable. Using in-app defaults."
            errorMessage = nil
        }
    }

    private func defaultSupportItems() -> [SupportItemRecord] {
        [
            SupportItemRecord(id: "phone", title: "Contact Phone", value: canonicalSupportPhone, type: "phone", isActive: true),
            SupportItemRecord(id: "email", title: "Support Email", value: canonicalSupportEmail, type: "email", isActive: true),
            SupportItemRecord(id: "website", title: "Support Website", value: canonicalSupportWebsite, type: "url", isActive: true),
            SupportItemRecord(id: "chat", title: "Live Chat", value: "Use AI Assistant for in-app help.", type: "chat", isActive: true)
        ]
    }

    private func normalizedSupportItems(_ source: [SupportItemRecord]) -> [SupportItemRecord] {
        source.map { item in
            let normalizedType = (item.type ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .lowercased()
            if normalizedType == "phone" {
                return SupportItemRecord(
                    id: item.id,
                    title: item.title ?? "Contact Phone",
                    value: canonicalSupportPhone,
                    type: item.type,
                    isActive: item.isActive
                )
            }
            if normalizedType == "email" {
                return SupportItemRecord(
                    id: item.id,
                    title: item.title ?? "Support Email",
                    value: canonicalSupportEmail,
                    type: item.type,
                    isActive: item.isActive
                )
            }
            if normalizedType == "url" || normalizedType == "link" {
                return SupportItemRecord(
                    id: item.id,
                    title: item.title ?? "Support Website",
                    value: canonicalSupportWebsite,
                    type: item.type,
                    isActive: item.isActive
                )
            }
            return item
        }
    }

    private func ensureCoreSupportItems(in source: [SupportItemRecord]) -> [SupportItemRecord] {
        var out = source
        let hasPhone = source.contains { ($0.type ?? "").lowercased() == "phone" }
        let hasEmail = source.contains { ($0.type ?? "").lowercased() == "email" }
        let hasWebsite = source.contains {
            let type = ($0.type ?? "").lowercased()
            return type == "url" || type == "link"
        }
        let hasChat = source.contains {
            let type = ($0.type ?? "").lowercased()
            return type == "chat" || type == "live_chat"
        }
        if !hasPhone {
            out.append(
                SupportItemRecord(
                    id: "fallback_phone",
                    title: "Contact Phone",
                    value: canonicalSupportPhone,
                    type: "phone",
                    isActive: true
                )
            )
        }
        if !hasEmail {
            out.append(
                SupportItemRecord(
                    id: "fallback_email",
                    title: "Support Email",
                    value: canonicalSupportEmail,
                    type: "email",
                    isActive: true
                )
            )
        }
        if !hasWebsite {
            out.append(
                SupportItemRecord(
                    id: "fallback_website",
                    title: "Support Website",
                    value: canonicalSupportWebsite,
                    type: "url",
                    isActive: true
                )
            )
        }
        if !hasChat {
            out.append(
                SupportItemRecord(
                    id: "fallback_chat",
                    title: "Live Chat",
                    value: "Use AI Assistant for in-app help.",
                    type: "chat",
                    isActive: true
                )
            )
        }
        return out
    }
}
