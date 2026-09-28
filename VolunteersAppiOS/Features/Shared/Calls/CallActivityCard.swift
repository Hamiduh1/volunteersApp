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
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .center, spacing: 12) {
                callIdentity

                Spacer(minLength: 0)

                VStack(alignment: .trailing, spacing: 8) {
                    if let timestamp = presentation.timestampText {
                        Text(timestamp)
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(presentation.accent)
                    }

                    if let onDelete {
                        Button(role: .destructive) {
                            onDelete()
                        } label: {
                            Group {
                                if isDeleting {
                                    ProgressView()
                                        .controlSize(.small)
                                } else {
                                    Image(systemName: "trash")
                                        .font(.caption.weight(.semibold))
                                }
                            }
                            .frame(width: 30, height: 30)
                            .background(
                                Circle()
                                    .fill(Color.red.opacity(0.12))
                            )
                        }
                        .buttonStyle(.plain)
                        .disabled(isDeleting)
                        .accessibilityLabel(isDeleting ? "Removing call record" : "Delete call record")
                    }
                }
            }

            flowTags

            if let detailLine = presentation.detailLine {
                Label(detailLine, systemImage: presentation.detailIcon)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }

            actionRow
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(cardBackground)
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .stroke(presentation.accent.opacity(0.16), lineWidth: 1)
        )
        .shadow(color: presentation.accent.opacity(0.07), radius: 10, x: 0, y: 5)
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
        HStack(alignment: .center, spacing: 12) {
            iconBadge

            VStack(alignment: .leading, spacing: 5) {
                Text(presentation.title)
                    .font(.headline.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)

                Text(presentation.summary)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
        }
        .contentShape(Rectangle())
    }

    @ViewBuilder
    private var actionRow: some View {
        HStack(spacing: 10) {
            if let onRedial {
                Button {
                    onRedial()
                } label: {
                    HStack(spacing: 6) {
                        if isRedialLoading {
                            ProgressView()
                                .tint(.white)
                                .controlSize(.small)
                        } else {
                            Image(systemName: presentation.redialIcon)
                                .font(.caption.weight(.bold))
                        }
                        Text(isRedialLoading ? "Calling…" : presentation.redialTitle)
                            .font(.caption.weight(.semibold))
                            .lineLimit(1)
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
                    .frame(maxWidth: .infinity)
                    .background(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(
                                LinearGradient(
                                    colors: canRedial || isRedialLoading ? presentation.actionGradient : [Color(.tertiaryLabel), Color(.tertiaryLabel)],
                                    startPoint: .leading,
                                    endPoint: .trailing
                                )
                            )
                    )
                }
                .buttonStyle(.plain)
                .disabled(!canRedial || isRedialLoading || isDeleting)
            }

            if let onOpenChat {
                Button(action: onOpenChat) {
                    Label("Chat", systemImage: "bubble.left.and.bubble.right")
                        .font(.caption.weight(.semibold))
                        .lineLimit(1)
                        .foregroundStyle(presentation.accent)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 10)
                        .frame(maxWidth: .infinity)
                        .background(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .fill(presentation.accent.opacity(0.10))
                        )
                }
                .buttonStyle(.plain)
                .disabled(isDeleting)
            }
        }
    }

    @ViewBuilder
    private var iconBadge: some View {
        ZStack(alignment: .bottomTrailing) {
            Circle()
                .fill(
                    LinearGradient(
                        colors: presentation.iconGradient,
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
                .frame(width: 50, height: 50)

            Image(systemName: presentation.primaryIcon)
                .font(.body.weight(.bold))
                .foregroundStyle(.white)

            Circle()
                .fill(Color(.systemBackground))
                .frame(width: 20, height: 20)
                .overlay(
                    Image(systemName: presentation.directionIcon)
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(presentation.accent)
                )
        }
        .accessibilityLabel("\(presentation.callTypeLabel) call, \(presentation.statusLabel)")
    }

    @ViewBuilder
    private var flowTags: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                tag(title: presentation.statusLabel, tint: presentation.accent, fill: presentation.accent.opacity(0.14))
                tag(title: presentation.callTypeLabel, tint: presentation.secondaryAccent, fill: presentation.secondaryAccent.opacity(0.12))
                if let scope = presentation.scopeLabel {
                    tag(title: scope, tint: .secondary, fill: Color(.tertiarySystemFill))
                }
                if let duration = presentation.durationLabel {
                    tag(title: duration, tint: .secondary, fill: Color(.tertiarySystemFill))
                }
            }
        }
    }

    @ViewBuilder
    private func tag(title: String, tint: Color, fill: Color) -> some View {
        Text(title)
            .font(.caption2.weight(.semibold))
            .foregroundStyle(tint)
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .background(
                Capsule(style: .continuous)
                    .fill(fill)
            )
    }

    @ViewBuilder
    private var cardBackground: some View {
        RoundedRectangle(cornerRadius: 18, style: .continuous)
            .fill(
                LinearGradient(
                    colors: [
                        Color(.systemBackground),
                        presentation.surfaceTint
                    ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            )
            .overlay(alignment: .topTrailing) {
                Circle()
                    .fill(presentation.accent.opacity(0.07))
                    .frame(width: 88, height: 88)
                    .offset(x: 28, y: -24)
            }
    }
}

private struct CallActivityPresentation {
    let title: String
    let summary: String
    let detailLine: String?
    let detailIcon: String
    let statusLabel: String
    let callTypeLabel: String
    let scopeLabel: String?
    let durationLabel: String?
    let timestampText: String?
    let primaryIcon: String
    let directionIcon: String
    let accent: Color
    let secondaryAccent: Color
    let surfaceTint: Color
    let iconGradient: [Color]
    let actionGradient: [Color]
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
        scopeLabel = isGroup ? "Group" : nil
        let groupedMissedCallCount = isMissed ? max(1, missedCallCount) : 1
        statusLabel = groupedMissedCallCount > 1
            ? "\(groupedMissedCallCount) missed"
            : Self.statusLabel(for: status, direction: direction)
        summary = groupedMissedCallCount > 1
            ? "\(groupedMissedCallCount) missed calls"
            : Self.summary(for: status, direction: direction, isVideo: isVideo)
        durationLabel = Self.durationLabel(for: call)
        timestampText = Self.timestampText(for: call.startedAt?.dateValue())
        detailLine = Self.detailLine(
            for: call,
            direction: direction,
            isGroup: isGroup,
            durationLabel: durationLabel,
            missedCallCount: groupedMissedCallCount
        )
        detailIcon = isMissed ? "exclamationmark.circle.fill" : "clock.arrow.circlepath"
        primaryIcon = Self.primaryIcon(isVideo: isVideo, isMissed: isMissed)
        directionIcon = Self.directionIcon(direction: direction, isMissed: isMissed)

        let palette = Self.palette(isVideo: isVideo, isMissed: isMissed, direction: direction)
        accent = palette.accent
        secondaryAccent = palette.secondary
        surfaceTint = palette.surface
        iconGradient = palette.gradient
        actionGradient = [palette.accent, palette.secondary]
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

    private static func detailLine(
        for call: CallLogRecord,
        direction: String,
        isGroup: Bool,
        durationLabel: String?,
        missedCallCount: Int
    ) -> String? {
        var parts: [String] = []

        if missedCallCount > 1 {
            parts.append("\(missedCallCount) missed calls from this person")
        } else {
            switch direction {
            case "incoming":
                parts.append("You received this call")
            case "outgoing":
                parts.append("You placed this call")
            case "missed":
                parts.append("Tap call again when you’re ready")
            default:
                break
            }
        }

        if isGroup {
            parts.append("Group conversation")
        }

        if let durationLabel {
            parts.append("Talk time \(durationLabel)")
        }

        let joined = parts.joined(separator: " · ")
        return joined.isEmpty ? nil : joined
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

    private static func palette(isVideo: Bool, isMissed: Bool, direction: String) -> (accent: Color, secondary: Color, surface: Color, gradient: [Color]) {
        if isMissed {
            return (
                accent: Color.red,
                secondary: Color.orange,
                surface: Color.red.opacity(0.08),
                gradient: [Color.red, Color.orange]
            )
        }
        if isVideo {
            return (
                accent: Color.indigo,
                secondary: Color.cyan,
                surface: Color.indigo.opacity(0.08),
                gradient: [Color.indigo, Color.cyan]
            )
        }
        if direction == "incoming" {
            return (
                accent: Color.green,
                secondary: Color.teal,
                surface: Color.green.opacity(0.08),
                gradient: [Color.green, Color.teal]
            )
        }
        return (
            accent: Color.blue,
            secondary: Color.teal,
            surface: Color.blue.opacity(0.08),
            gradient: [Color.blue, Color.teal]
        )
    }
}
