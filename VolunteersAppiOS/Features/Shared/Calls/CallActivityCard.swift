import SwiftUI
import FirebaseCore

/// WhatsApp-style call history row: avatar, name (red when missed), direction arrow with
/// outcome and duration, time, and a one-tap call-back button.
struct CallActivityCard: View {
    let call: CallLogRecord
    var missedCallCount: Int = 1
    var photoUrl: String? = nil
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
            if let onOpenChat {
                Button(action: onOpenChat) {
                    rowContent
                }
                .buttonStyle(.plain)
                .disabled(isDeleting)
                .accessibilityHint("Opens the related conversation")
            } else {
                rowContent
            }

            if let onRedial {
                Button(action: onRedial) {
                    Group {
                        if isRedialLoading {
                            ProgressView()
                                .controlSize(.small)
                        } else {
                            Image(systemName: presentation.redialIcon)
                                .font(.system(size: 19, weight: .regular))
                        }
                    }
                    .foregroundStyle(ChatPalette.brand)
                    .frame(width: 40, height: 40)
                    .contentShape(Circle())
                }
                .buttonStyle(.borderless)
                .disabled(!canRedial || isRedialLoading || isDeleting)
                .accessibilityLabel(
                    isRedialLoading
                        ? "Starting \(presentation.callTypeLabel.lowercased()) call"
                        : "\(presentation.redialTitle) \(presentation.title)"
                )
            }
        }
        .padding(.vertical, 6)
        .opacity(isDeleting ? 0.5 : 1)
        .contextMenu {
            if let onOpenChat {
                Button("Message", systemImage: "message") {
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
                Button("Delete from call history", systemImage: "trash", role: .destructive) {
                    onDelete()
                }
                .disabled(isDeleting)
            }
        }
    }

    private var rowContent: some View {
        HStack(spacing: 13) {
            avatar

            VStack(alignment: .leading, spacing: 3) {
                Text(presentation.titleWithCount)
                    .font(.body.weight(.semibold))
                    .foregroundStyle(presentation.isMissed ? Color.red : Color.primary)
                    .lineLimit(1)

                HStack(spacing: 5) {
                    Image(systemName: presentation.directionIcon)
                        .font(.caption.weight(.bold))
                        .foregroundStyle(presentation.directionTint)
                    Text(presentation.subtitle)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }

            Spacer(minLength: 8)

            if let timestamp = presentation.timestampText {
                Text(timestamp)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                    .lineLimit(1)
            }
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityLabel(presentation.accessibilityLabel)
    }

    @ViewBuilder
    private var avatar: some View {
        let size: CGFloat = 48
        if let photoUrl, let url = URL(string: photoUrl), !photoUrl.isEmpty {
            AsyncImage(url: url) { phase in
                if case .success(let image) = phase {
                    image
                        .resizable()
                        .scaledToFill()
                } else {
                    initialsAvatar(size: size)
                }
            }
            .frame(width: size, height: size)
            .clipShape(Circle())
        } else {
            initialsAvatar(size: size)
        }
    }

    private func initialsAvatar(size: CGFloat) -> some View {
        let accent: Color = presentation.isGroup ? .indigo : ChatPalette.brand
        return ZStack {
            Circle()
                .fill(
                    LinearGradient(
                        colors: [accent.opacity(0.82), accent.opacity(0.42)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
            if presentation.isGroup {
                Image(systemName: "person.3.fill")
                    .font(.system(size: size * 0.3, weight: .semibold))
                    .foregroundStyle(.white)
            } else {
                Text(avatarInitials)
                    .font(.system(size: size * 0.34, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
            }
        }
        .frame(width: size, height: size)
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
    let titleWithCount: String
    let subtitle: String
    let callTypeLabel: String
    let timestampText: String?
    let directionIcon: String
    let directionTint: Color
    let isMissed: Bool
    let isGroup: Bool
    let redialTitle: String
    let redialIcon: String
    let accessibilityLabel: String

    init(call: CallLogRecord, missedCallCount: Int) {
        let isVideo = call.isVideoCall
        isGroup = call.isGroupCallRecord
        isMissed = call.isMissedIncoming
        let outcome = call.outcome
        let isOutgoing = call.isOutgoingCall

        let resolvedTitle = (call.peerName ?? call.groupName ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        title = resolvedTitle.isEmpty ? (isGroup ? "Group call" : "Unknown user") : resolvedTitle
        let count = isMissed ? max(1, missedCallCount) : 1
        titleWithCount = count > 1 ? "\(title) (\(count))" : title

        callTypeLabel = isVideo ? "Video" : "Voice"
        redialTitle = isVideo ? "Video call" : "Voice call"
        redialIcon = isVideo ? "video" : "phone"

        if isOutgoing {
            directionIcon = "arrow.up.right"
        } else {
            directionIcon = "arrow.down.left"
        }
        directionTint = isMissed ? .red : (outcome == .inProgress ? ChatPalette.brand : Color(.systemGreen))

        var parts: [String] = []
        if isGroup { parts.append("Group") }
        switch (isOutgoing, outcome) {
        case (_, .inProgress):
            parts.append(isOutgoing ? "Calling…" : "Incoming…")
        case (true, .unanswered), (true, .declined):
            parts.append("Outgoing · No answer")
        case (true, _):
            parts.append("Outgoing")
        case (false, .declined):
            parts.append("Declined")
        case (false, _) where isMissed:
            parts.append("Missed")
        case (false, _):
            parts.append("Incoming")
        }
        if isVideo { parts.append("Video") }
        if let duration = Self.durationLabel(for: call) {
            parts.append(duration)
        }
        subtitle = parts.joined(separator: " · ")

        let date = call.startedAt?.dateValue()
        timestampText = date.map { ChatDateLabel.listTimestamp(for: $0) }

        var spoken = [titleWithCount, subtitle]
        if let date {
            spoken.append(date.formatted(date: .abbreviated, time: .shortened))
        }
        accessibilityLabel = spoken.joined(separator: ", ")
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
}
