import SwiftUI
import FirebaseCore

struct CallActivityCard: View {
    let call: CallLogRecord
    var missedCallCount: Int = 1
    var canRedial: Bool = false
    var isRedialLoading: Bool = false
    var isDeleting: Bool = false
    var onRedial: (() -> Void)? = nil
    var onOpenChat: (() -> Void)? = nil
    var onDelete: (() -> Void)? = nil

    private var presentation: CallActivityPresentation {
        CallActivityPresentation(call: call, missedCallCount: missedCallCount)
    }

    var body: some View {
        HStack(spacing: 12) {
            callIdentity

            Spacer(minLength: 8)

            VStack(alignment: .trailing, spacing: 7) {
                if let timestamp = presentation.timestampText {
                    Text(timestamp)
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                quickActions
            }
        }
        .padding(12)
        .background(cardBackground)
        .overlay(cardBorder)
        .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .contextMenu {
            if let onOpenChat {
                Button("Message", systemImage: "message.fill") {
                    onOpenChat()
                }
            }
            if let onRedial {
                Button(presentation.redialTitle, systemImage: presentation.redialIcon) {
                    onRedial()
                }
                .disabled(!canRedial || isRedialLoading || isDeleting)
            }
            if let onDelete {
                Button("Delete", systemImage: "trash", role: .destructive) {
                    onDelete()
                }
                .disabled(isDeleting)
            }
        }
    }

    @ViewBuilder
    private var callIdentity: some View {
        if let onOpenChat {
            Button(action: onOpenChat) {
                callIdentityContent
            }
            .buttonStyle(.plain)
            .disabled(isDeleting)
            .accessibilityHint("Opens the related conversation")
        } else {
            callIdentityContent
        }
    }

    private var callIdentityContent: some View {
        HStack(alignment: .center, spacing: 11) {
            iconBadge

            VStack(alignment: .leading, spacing: 3) {
                Text(presentation.title)
                    .font(.body.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)

                HStack(spacing: 4) {
                    Image(systemName: presentation.directionIcon)
                        .font(.caption2.weight(.bold))
                    Text(compactMetadata)
                        .lineLimit(1)
                }
                .font(.caption)
                .foregroundStyle(presentation.accent)
            }
        }
        .contentShape(Rectangle())
    }

    @ViewBuilder
    private var quickActions: some View {
        HStack(spacing: 8) {
            if let onOpenChat {
                Button(action: onOpenChat) {
                    actionIcon(icon: "message.fill", tint: .indigo)
                }
                .buttonStyle(.plain)
                .disabled(isDeleting)
                .accessibilityLabel("Message \(presentation.title)")
                .accessibilityHint("Opens the related conversation")
            }

            if let onRedial {
                Button(action: onRedial) {
                    actionIcon(
                        icon: presentation.redialIcon,
                        tint: presentation.accent,
                        isLoading: isRedialLoading
                    )
                }
                .buttonStyle(.plain)
                .disabled(!canRedial || isRedialLoading || isDeleting)
                .accessibilityLabel(isRedialLoading ? "Starting \(presentation.callTypeLabel.lowercased()) call" : "\(presentation.redialTitle) \(presentation.title)")
            }
        }
    }

    private func actionIcon(icon: String, tint: Color, isLoading: Bool = false) -> some View {
        Group {
            if isLoading {
                ProgressView()
                    .controlSize(.mini)
            } else {
                Image(systemName: icon)
                    .font(.caption.weight(.bold))
            }
        }
        .foregroundStyle(tint)
        .frame(width: 34, height: 34)
        .background(Circle().fill(tint.opacity(0.12)))
    }

    private var cardBackground: some View {
        RoundedRectangle(cornerRadius: 18, style: .continuous)
            .fill(Color(.secondarySystemBackground))
            .overlay(alignment: .topTrailing) {
                Circle()
                    .fill(presentation.accent.opacity(0.08))
                    .frame(width: 74, height: 74)
                    .offset(x: 22, y: -26)
            }
    }

    private var cardBorder: some View {
        RoundedRectangle(cornerRadius: 18, style: .continuous)
            .stroke(presentation.accent.opacity(0.16), lineWidth: 1)
    }

    @ViewBuilder
    private var iconBadge: some View {
        HStack(alignment: .bottom, spacing: 4) {
            Circle()
                .fill(presentation.accent.opacity(0.14))
                .frame(width: 44, height: 44)
                .overlay {
                    Text(avatarInitials)
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(presentation.accent)
                }

            Image(systemName: presentation.primaryIcon)
                .font(.system(size: 9, weight: .bold))
                .foregroundStyle(presentation.accent)
                .frame(width: 22, height: 22)
                .background(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(presentation.accent.opacity(0.12))
                )
                .accessibilityHidden(true)
        }
        .fixedSize()
        .accessibilityLabel("\(presentation.title), \(presentation.callTypeLabel) call, \(presentation.statusLabel)")
    }

    private var compactMetadata: String {
        var parts = [presentation.summary]
        if let duration = presentation.durationLabel {
            parts.append(duration)
        }
        return parts.joined(separator: " · ")
    }

    private var avatarInitials: String {
        let letters = presentation.title
            .split(whereSeparator: { $0.isWhitespace })
            .prefix(2)
            .compactMap { $0.first.map(String.init) }
            .joined()
        return letters.isEmpty ? "?" : letters.uppercased()
    }
}

private struct CallActivityPresentation {
    let title: String
    let summary: String
    let statusLabel: String
    let callTypeLabel: String
    let durationLabel: String?
    let timestampText: String?
    let primaryIcon: String
    let directionIcon: String
    let accent: Color
    let redialTitle: String
    let redialIcon: String

    init(call: CallLogRecord, missedCallCount: Int) {
        let isVideo = ((call.type ?? call.callType ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == "video")
        let isGroup = call.isGroupCall ?? call.isGroup ?? false
        let status = (call.status ?? "unknown").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let direction = (call.direction ?? "unknown").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let isMissed = status == "missed" || direction == "missed"

        let resolvedTitle = (call.peerName ?? call.groupName ?? (isGroup ? "Group Call" : "Unknown user"))
            .trimmingCharacters(in: .whitespacesAndNewlines)
        title = resolvedTitle.isEmpty ? (isGroup ? "Group Call" : "Unknown user") : resolvedTitle

        callTypeLabel = isVideo ? "Video" : "Voice"
        let groupedMissedCallCount = isMissed ? max(1, missedCallCount) : 1
        statusLabel = groupedMissedCallCount > 1
            ? "\(groupedMissedCallCount) missed"
            : Self.statusLabel(for: status, direction: direction)
        summary = groupedMissedCallCount > 1
            ? "\(groupedMissedCallCount) missed calls"
            : Self.summary(for: status, direction: direction, isVideo: isVideo)
        durationLabel = Self.durationLabel(for: call)
        timestampText = Self.timestampText(for: call.startedAt?.dateValue())
        primaryIcon = Self.primaryIcon(isVideo: isVideo, isMissed: isMissed)
        directionIcon = Self.directionIcon(direction: direction, isMissed: isMissed)

        accent = Self.accent(isVideo: isVideo, isMissed: isMissed, direction: direction)
        redialTitle = isVideo ? "Video Again" : "Call Again"
        redialIcon = isVideo ? "video.fill" : "phone.fill"
    }

    private static func statusLabel(for status: String, direction: String) -> String {
        if status == "missed" || direction == "missed" { return "Missed" }
        switch status {
        case "received", "connected", "answered", "accepted", "ended":
            return direction == "outgoing" ? "Outgoing" : "Incoming"
        case "dialed", "outgoing":
            return "Outgoing"
        case "rejected", "declined", "failed":
            return "Declined"
        case "pending", "ringing":
            return "Ringing"
        default:
            switch direction {
            case "incoming":
                return "Incoming"
            case "outgoing":
                return "Outgoing"
            default:
                return "Recent"
            }
        }
    }

    private static func summary(for status: String, direction: String, isVideo: Bool) -> String {
        let medium = isVideo ? "Video" : "Voice"
        if status == "missed" || direction == "missed" {
            return "Missed \(medium.lowercased()) call"
        }
        if status == "rejected" || status == "declined" || status == "failed" {
            return "\(medium) call wasn’t completed"
        }
        switch direction {
        case "outgoing":
            return "Outgoing \(medium.lowercased()) call"
        case "incoming":
            return "Incoming \(medium.lowercased()) call"
        default:
            return "\(medium) call"
        }
    }

    private static func durationLabel(for call: CallLogRecord) -> String? {
        let seconds = call.durationSec ?? call.durationSeconds ?? 0
        guard seconds > 0 else { return nil }

        let formatter = DateComponentsFormatter()
        formatter.allowedUnits = seconds >= 3600 ? [.hour, .minute, .second] : [.minute, .second]
        formatter.unitsStyle = .abbreviated
        formatter.zeroFormattingBehavior = [.dropLeading]
        return formatter.string(from: TimeInterval(seconds))
    }

    private static func timestampText(for date: Date?) -> String? {
        guard let date else { return nil }
        if Calendar.current.isDateInToday(date) {
            return date.formatted(date: .omitted, time: .shortened)
        }
        if Calendar.current.isDateInYesterday(date) {
            return "Yesterday"
        }
        return date.formatted(date: .abbreviated, time: .shortened)
    }

    private static func primaryIcon(isVideo: Bool, isMissed: Bool) -> String {
        if isVideo { return isMissed ? "video.slash.fill" : "video.fill" }
        return isMissed ? "phone.down.fill" : "phone.fill"
    }

    private static func directionIcon(direction: String, isMissed: Bool) -> String {
        if isMissed { return "phone.down.fill" }
        switch direction {
        case "outgoing":
            return "arrow.up.right"
        case "incoming":
            return "arrow.down.left"
        default:
            return "waveform"
        }
    }

    private static func accent(isVideo: Bool, isMissed: Bool, direction: String) -> Color {
        if isMissed { return .red }
        if isVideo { return .indigo }
        return direction == "incoming" ? .green : .blue
    }
}
