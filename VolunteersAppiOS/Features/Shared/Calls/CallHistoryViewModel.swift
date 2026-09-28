import Foundation
import Combine
import FirebaseCore
import FirebaseCore

enum CallHistoryFilter: String, CaseIterable, Identifiable {
    case all
    case audio
    case video
    case missed

    var id: String { rawValue }
    var title: String { rawValue.capitalized }
}

enum CallDirectionFilter: String, CaseIterable, Identifiable {
    case all
    case incoming
    case outgoing
    case missed

    var id: String { rawValue }
    var title: String { rawValue.capitalized }
}

/// A display-only call-history row. The underlying call records remain separate so
/// activity retention and deletion continue to use their original document ids.
struct CallHistoryDisplayGroup: Identifiable {
    let id: String
    let representative: CallLogRecord
    let calls: [CallLogRecord]

    var missedCallCount: Int {
        calls.count
    }

    var isMissedCallBundle: Bool {
        calls.count > 1
    }

    fileprivate init(representative: CallLogRecord, calls: [CallLogRecord], id: String) {
        self.id = id
        self.representative = representative
        self.calls = calls
    }
}

@MainActor
final class CallHistoryViewModel: ObservableObject {
    static let pageSize = 12

    @Published private(set) var callLogs: [CallLogRecord] = []
    @Published var selectedFilter: CallHistoryFilter = .all {
        didSet { resetVisibleLimit() }
    }
    @Published var directionFilter: CallDirectionFilter = .all {
        didSet { resetVisibleLimit() }
    }
    @Published var query = "" {
        didSet { resetVisibleLimit() }
    }
    @Published var isLoading = false
    @Published var statusMessage: String?
    @Published var errorMessage: String?
    @Published private(set) var visibleLimit = pageSize
    @Published private(set) var deletingCallLogIds: Set<String> = []

    private let repository = CallsRepository()

    var filteredCallLogs: [CallLogRecord] {
        let byType: [CallLogRecord]
        switch selectedFilter {
        case .all:
            byType = callLogs
        case .audio:
            byType = callLogs.filter { (($0.type ?? $0.callType ?? "").lowercased() != "video") }
        case .video:
            byType = callLogs.filter { (($0.type ?? $0.callType ?? "").lowercased() == "video") }
        case .missed:
            byType = callLogs.filter { ($0.status ?? "").lowercased() == "missed" }
        }

        let byDirection: [CallLogRecord]
        switch directionFilter {
        case .all:
            byDirection = byType
        case .incoming:
            byDirection = byType.filter { ($0.direction ?? "").lowercased() == "incoming" }
        case .outgoing:
            byDirection = byType.filter { ($0.direction ?? "").lowercased() == "outgoing" }
        case .missed:
            byDirection = byType.filter { ($0.status ?? "").lowercased() == "missed" || ($0.direction ?? "").lowercased() == "missed" }
        }

        let cleanQuery = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !cleanQuery.isEmpty else { return byDirection }
        return byDirection.filter { call in
            (call.peerName ?? "").lowercased().contains(cleanQuery)
                || (call.peerUid ?? "").lowercased().contains(cleanQuery)
                || (call.groupName ?? "").lowercased().contains(cleanQuery)
                || (call.status ?? "").lowercased().contains(cleanQuery)
                || (call.type ?? call.callType ?? "").lowercased().contains(cleanQuery)
        }
    }

    /// Bundles adjacent missed calls from the same direct conversation on the same
    /// local day. A completed call, a different person, or a new day starts a new row.
    var filteredCallGroups: [CallHistoryDisplayGroup] {
        var groups: [CallHistoryDisplayGroup] = []

        for call in filteredCallLogs {
            guard let groupingKey = missedCallGroupingKey(for: call) else {
                groups.append(singleCallGroup(for: call))
                continue
            }

            guard let previous = groups.last,
                  previous.id == "missed:\(groupingKey)" else {
                groups.append(
                    CallHistoryDisplayGroup(
                        representative: call,
                        calls: [call],
                        id: "missed:\(groupingKey)"
                    )
                )
                continue
            }

            groups[groups.count - 1] = CallHistoryDisplayGroup(
                representative: previous.representative,
                calls: previous.calls + [call],
                id: previous.id
            )
        }

        return groups
    }

    var displayedCallLogs: [CallLogRecord] {
        Array(filteredCallLogs.prefix(visibleLimit))
    }

    var displayedCallGroups: [CallHistoryDisplayGroup] {
        Array(filteredCallGroups.prefix(visibleLimit))
    }

    var hasMoreCallLogs: Bool {
        filteredCallGroups.count > visibleLimit
    }

    var remainingCallLogCount: Int {
        max(0, filteredCallGroups.count - visibleLimit)
    }

    var missedCount: Int {
        callLogs.filter { ($0.status ?? "").lowercased() == "missed" || ($0.direction ?? "").lowercased() == "missed" }.count
    }

    func showMoreCalls() {
        visibleLimit += Self.pageSize
    }

    func resetVisibleLimit() {
        visibleLimit = Self.pageSize
    }

    func refresh(user: AppSessionUser) async {
        isLoading = true
        errorMessage = nil
        statusMessage = nil
        defer { isLoading = false }

        do {
            callLogs = try await repository.fetchCallLogs(uid: user.uid)
            resetVisibleLimit()
            statusMessage = callLogs.isEmpty
                ? "No call records found."
                : "Loaded \(callLogs.count) call records (\(missedCount) missed)."
        } catch {
            errorMessage = AppErrorMapper.message(from: error)
        }
    }

    func deleteCallGroup(_ group: CallHistoryDisplayGroup, user: AppSessionUser) async {
        let calls = group.calls
        let callLogIds = calls.compactMap { call -> String? in
            let id = call.id?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return id.isEmpty ? nil : id
        }
        guard !callLogIds.isEmpty, callLogIds.count == calls.count else {
            errorMessage = "One or more call records cannot be removed because an id is missing."
            return
        }
        guard deletingCallLogIds.isDisjoint(with: callLogIds) else { return }

        deletingCallLogIds.formUnion(callLogIds)
        defer { deletingCallLogIds.subtract(callLogIds) }

        do {
            for call in calls {
                let callLogId = call.id?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                try await repository.hideCallHistoryEntry(
                    uid: user.uid,
                    callLogId: callLogId,
                    chatId: call.chatId
                )
                callLogs.removeAll { ($0.id ?? "").trimmingCharacters(in: .whitespacesAndNewlines) == callLogId }
            }
            if visibleLimit > Self.pageSize {
                visibleLimit = max(Self.pageSize, min(visibleLimit, filteredCallGroups.count + 1))
            }
            statusMessage = calls.count == 1
                ? "Call record removed."
                : "\(calls.count) missed call records removed."
        } catch {
            errorMessage = AppErrorMapper.message(from: error)
        }
    }

    func isDeletingCallGroup(_ group: CallHistoryDisplayGroup) -> Bool {
        group.calls.contains { call in
            let callLogId = call.id?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return deletingCallLogIds.contains(callLogId)
        }
    }

    private func singleCallGroup(for call: CallLogRecord) -> CallHistoryDisplayGroup {
        let callId = call.id?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let timestamp = call.startedAt?.dateValue().timeIntervalSince1970 ?? 0
        let fallbackId = [
            call.chatId ?? "",
            call.peerUid ?? "",
            call.callerId ?? "",
            call.receiverId ?? "",
            String(timestamp)
        ].joined(separator: ":")
        return CallHistoryDisplayGroup(
            representative: call,
            calls: [call],
            id: "call:\(callId.isEmpty ? fallbackId : callId)"
        )
    }

    private func missedCallGroupingKey(for call: CallLogRecord) -> String? {
        let status = (call.status ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let direction = (call.direction ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let isGroup = call.isGroupCall ?? call.isGroup ?? false
        guard !isGroup, (status == "missed" || direction == "missed") else { return nil }

        let conversationKey = (call.chatId ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let peerKey = (call.peerUid ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let identity = !conversationKey.isEmpty ? "chat:\(conversationKey)" : "peer:\(peerKey)"
        guard identity != "peer:" else { return nil }

        guard let date = call.startedAt?.dateValue() else { return nil }
        let day = Calendar.current.startOfDay(for: date).timeIntervalSince1970
        return "\(identity):\(Int(day))"
    }
}
