import SwiftUI
import FirebaseCore

/// How a call ended, normalized across server history (`completed` / `missed`), older client
/// statuses and Android payloads.
enum CallOutcome: Equatable {
    case inProgress
    case answered
    case unanswered
    case declined
    case unknown

    /// History rows stay `ringing` when the terminal write never landed; past this age the call is over.
    static let ringingStaleAfter: TimeInterval = 120

    init(rawStatus: String?, startedAt: Date?, now: Date = Date()) {
        let status = (rawStatus ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        switch status {
        case "completed", "received", "answered", "connected", "accepted", "ended":
            self = .answered
        case "missed", "no_answer", "noanswer", "unanswered", "cancelled", "canceled", "timeout", "failed":
            self = .unanswered
        case "declined", "rejected", "busy":
            self = .declined
        case "ringing", "pending", "calling":
            if let startedAt, now.timeIntervalSince(startedAt) < Self.ringingStaleAfter {
                self = .inProgress
            } else {
                self = .unanswered
            }
        default:
            self = .unknown
        }
    }
}

extension CallLogRecord {
    var isVideoCall: Bool {
        (type ?? callType ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == "video"
    }

    var isGroupCallRecord: Bool {
        isGroupCall ?? isGroup ?? false
    }

    var isOutgoingCall: Bool {
        (direction ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == "outgoing"
    }

    var outcome: CallOutcome {
        CallOutcome(rawStatus: status, startedAt: startedAt?.dateValue())
    }

    /// Missed from this user's point of view: an incoming call nobody answered.
    /// Unanswered outgoing calls are shown as outgoing, like WhatsApp.
    var isMissedIncoming: Bool {
        let normalizedDirection = (direction ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if normalizedDirection == "missed" { return true }
        guard !isOutgoingCall else { return false }
        return outcome == .unanswered
    }
}

/// One-line call preview for a chat row, e.g. "Missed voice call" or "Outgoing video call".
struct ChatRowCallLine {
    let text: String
    let iconName: String
    let tint: Color
    let isMissedIncoming: Bool

    init(conversation: ChatConversationRecord, currentUid: String, callDate: Date) {
        let cleanUid = currentUid.trimmingCharacters(in: .whitespacesAndNewlines)
        let initiator = (conversation.lastCallInitiatorId ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let isOutgoing = !initiator.isEmpty && initiator == cleanUid
        let isVideo = (conversation.lastCallType ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == "video"
        let medium = isVideo ? "video call" : "voice call"
        let scopedMedium = conversation.isGroupChat ? "group \(medium)" : medium
        let outcome = CallOutcome(rawStatus: conversation.lastCallStatus, startedAt: callDate)

        if isVideo {
            iconName = "video.fill"
        } else {
            iconName = isOutgoing ? "phone.arrow.up.right.fill" : "phone.arrow.down.left.fill"
        }

        switch (isOutgoing, outcome) {
        case (true, .inProgress):
            text = "Calling…"
            tint = ChatPalette.brand
            isMissedIncoming = false
        case (true, .unanswered), (true, .declined):
            text = "\(scopedMedium.prefix(1).uppercased() + scopedMedium.dropFirst()) · No answer"
            tint = .secondary
            isMissedIncoming = false
        case (true, _):
            text = "Outgoing \(scopedMedium)"
            tint = .secondary
            isMissedIncoming = false
        case (false, .inProgress):
            text = "Incoming \(scopedMedium)…"
            tint = ChatPalette.brand
            isMissedIncoming = false
        case (false, .unanswered):
            text = "Missed \(scopedMedium)"
            tint = .red
            isMissedIncoming = true
        case (false, .declined):
            text = "Declined \(scopedMedium)"
            tint = .secondary
            isMissedIncoming = false
        case (false, _):
            text = "Incoming \(scopedMedium)"
            tint = .secondary
            isMissedIncoming = false
        }
    }
}
