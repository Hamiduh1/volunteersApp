import SwiftUI

// MARK: - Inbox tab bar (Chats / Invitations / Calls)

struct SocialInboxTabSelector: View {
    @Binding var selection: SocialInboxTab
    let pendingInvitationCount: Int
    let missedCallCount: Int
    let accent: Color

    var body: some View {
        HStack(spacing: 10) {
            tabButton(
                tab: .chats,
                title: "Chats",
                icon: "bubble.left.and.bubble.right.fill",
                badge: nil
            )
            tabButton(
                tab: .invitations,
                title: "Invites",
                icon: "envelope.open.fill",
                badge: pendingInvitationCount > 0 ? pendingInvitationCount : nil
            )
            tabButton(
                tab: .calls,
                title: "Calls",
                icon: "phone.fill",
                badge: missedCallCount > 0 ? missedCallCount : nil
            )
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Social inbox sections")
    }

    @ViewBuilder
    private func tabButton(
        tab: SocialInboxTab,
        title: String,
        icon: String,
        badge: Int?
    ) -> some View {
        let isSelected = selection == tab

        Button {
            withAnimation(.spring(response: 0.32, dampingFraction: 0.82)) {
                selection = tab
            }
        } label: {
            VStack(spacing: 8) {
                ZStack(alignment: .topTrailing) {
                    Image(systemName: icon)
                        .font(.title3.weight(.semibold))
                        .symbolRenderingMode(.hierarchical)
                        .frame(width: 44, height: 44)
                        .background(
                            Circle()
                                .fill(isSelected ? Color.white.opacity(0.22) : accent.opacity(0.12))
                        )

                    if let badge, badge > 0 {
                        Text(badge > 99 ? "99+" : "\(badge)")
                            .font(.system(size: 10, weight: .bold, design: .rounded))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 2)
                            .background(Capsule(style: .continuous).fill(Color.orange))
                            .offset(x: 6, y: -4)
                    }
                }

                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 12)
            .padding(.horizontal, 6)
            .foregroundStyle(isSelected ? Color.white : accent)
            .background {
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(
                        isSelected
                            ? AnyShapeStyle(
                                LinearGradient(
                                    colors: [accent, accent.opacity(0.72)],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                )
                            )
                            : AnyShapeStyle(Color(.tertiarySystemFill).opacity(0.72))
                    )
            }
            .overlay {
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .stroke(isSelected ? Color.white.opacity(0.22) : accent.opacity(0.14), lineWidth: 1)
            }
            .shadow(color: isSelected ? accent.opacity(0.28) : .clear, radius: 10, x: 0, y: 5)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? [.isSelected, .isButton] : .isButton)
    }
}

// MARK: - Filter chip bars

struct SocialInboxInvitationFilterBar: View {
    @Binding var selection: InvitationStatusFilter
    let accent: Color

    var body: some View {
        SocialInboxFilterChipBar(
            accent: accent,
            items: InvitationStatusFilter.allCases.map { filter in
                SocialInboxFilterChipItem(
                    id: filter.id,
                    title: filter.title,
                    icon: invitationIcon(for: filter)
                )
            },
            selection: Binding(
                get: { selection.id },
                set: { newId in
                    if let match = InvitationStatusFilter.allCases.first(where: { $0.id == newId }) {
                        selection = match
                    }
                }
            )
        )
    }

    private func invitationIcon(for filter: InvitationStatusFilter) -> String {
        switch filter {
        case .all: return "tray.full.fill"
        case .pending: return "hourglass.circle.fill"
        case .accepted: return "checkmark.circle.fill"
        case .declined: return "xmark.circle.fill"
        }
    }
}

struct SocialInboxCallTypeFilterBar: View {
    @Binding var selection: CallHistoryFilter
    let accent: Color

    var body: some View {
        SocialInboxFilterChipBar(
            accent: accent,
            items: CallHistoryFilter.allCases.map { filter in
                SocialInboxFilterChipItem(
                    id: filter.id,
                    title: filter.title,
                    icon: callTypeIcon(for: filter)
                )
            },
            selection: Binding(
                get: { selection.id },
                set: { newId in
                    if let match = CallHistoryFilter.allCases.first(where: { $0.id == newId }) {
                        selection = match
                    }
                }
            )
        )
    }

    private func callTypeIcon(for filter: CallHistoryFilter) -> String {
        switch filter {
        case .all: return "phone.fill"
        case .audio: return "phone.arrow.up.right.fill"
        case .video: return "video.fill"
        case .missed: return "phone.down.fill"
        }
    }
}

struct SocialInboxCallDirectionFilterBar: View {
    @Binding var selection: CallDirectionFilter
    let accent: Color

    var body: some View {
        SocialInboxFilterChipBar(
            accent: accent,
            items: CallDirectionFilter.allCases.map { filter in
                SocialInboxFilterChipItem(
                    id: filter.id,
                    title: filter.title,
                    icon: callDirectionIcon(for: filter)
                )
            },
            selection: Binding(
                get: { selection.id },
                set: { newId in
                    if let match = CallDirectionFilter.allCases.first(where: { $0.id == newId }) {
                        selection = match
                    }
                }
            )
        )
    }

    private func callDirectionIcon(for filter: CallDirectionFilter) -> String {
        switch filter {
        case .all: return "arrow.left.arrow.right"
        case .incoming: return "phone.arrow.down.left.fill"
        case .outgoing: return "phone.arrow.up.right.fill"
        case .missed: return "phone.badge.waveform.fill"
        }
    }
}

struct SocialInboxFilterChipItem: Identifiable, Equatable {
    let id: String
    let title: String
    let icon: String
}

struct SocialInboxFilterChipBar: View {
    let accent: Color
    let items: [SocialInboxFilterChipItem]
    @Binding var selection: String

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 10) {
                ForEach(items) { item in
                    chip(for: item)
                }
            }
            .padding(.vertical, 2)
        }
    }

    @ViewBuilder
    private func chip(for item: SocialInboxFilterChipItem) -> some View {
        let isSelected = selection == item.id

        Button {
            withAnimation(.spring(response: 0.28, dampingFraction: 0.84)) {
                selection = item.id
            }
        } label: {
            HStack(spacing: 8) {
                Image(systemName: item.icon)
                    .font(.body.weight(.semibold))
                    .symbolRenderingMode(.hierarchical)

                Text(item.title)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
            }
            .foregroundStyle(isSelected ? Color.white : accent)
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .background {
                Capsule(style: .continuous)
                    .fill(
                        isSelected
                            ? AnyShapeStyle(
                                LinearGradient(
                                    colors: [accent, accent.opacity(0.78)],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                )
                            )
                            : AnyShapeStyle(accent.opacity(0.10))
                    )
            }
            .overlay {
                Capsule(style: .continuous)
                    .stroke(isSelected ? Color.white.opacity(0.20) : accent.opacity(0.18), lineWidth: 1)
            }
            .shadow(color: isSelected ? accent.opacity(0.22) : .clear, radius: 8, x: 0, y: 4)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? [.isSelected, .isButton] : .isButton)
    }
}
