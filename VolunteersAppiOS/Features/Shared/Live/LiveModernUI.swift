import SwiftUI

enum LiveModernStyle {
    static let cardRadius: CGFloat = 20
    static let chipRadius: CGFloat = 10
}

/// Live brand colors: indigo-to-teal accents and a coral-to-violet on-air signal.
/// Destructive actions (end, delete, block) and warnings intentionally stay system red.
enum LivePalette {
    static let indigo = Color(red: 0.40, green: 0.36, blue: 0.98)
    static let teal = Color(red: 0.08, green: 0.78, blue: 0.72)
    static let onAir = Color(red: 1.00, green: 0.33, blue: 0.47)
    static let onAirDeep = Color(red: 0.70, green: 0.27, blue: 0.96)
    static let ink = Color(red: 0.05, green: 0.06, blue: 0.14)
    static let accent = indigo

    static let accentGradient = LinearGradient(
        colors: [indigo, teal],
        startPoint: .leading,
        endPoint: .trailing
    )
    static let onAirGradient = LinearGradient(
        colors: [onAir, onAirDeep],
        startPoint: .leading,
        endPoint: .trailing
    )
    static let heroColors: [Color] = [
        Color(red: 0.07, green: 0.09, blue: 0.25),
        Color(red: 0.22, green: 0.18, blue: 0.56),
        Color(red: 0.04, green: 0.40, blue: 0.47)
    ]
    static let stageBackdrop: [Color] = [
        ink,
        Color(red: 0.09, green: 0.08, blue: 0.24),
        Color(red: 0.04, green: 0.20, blue: 0.27)
    ]
}

// MARK: - Hero & stats

struct LiveStudioHeroHeader: View {
    let liveCount: Int
    let canHost: Bool

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            RoundedRectangle(cornerRadius: LiveModernStyle.cardRadius, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: LivePalette.heroColors,
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
                .overlay(
                    RoundedRectangle(cornerRadius: LiveModernStyle.cardRadius, style: .continuous)
                        .stroke(Color.white.opacity(0.12), lineWidth: 1)
                )

            RadialGradient(
                colors: [LivePalette.teal.opacity(0.40), Color.clear],
                center: .topTrailing,
                startRadius: 8,
                endRadius: 180
            )
            .clipShape(RoundedRectangle(cornerRadius: LiveModernStyle.cardRadius, style: .continuous))

            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    Image(systemName: "dot.radiowaves.left.and.right")
                        .font(.caption.weight(.bold))
                    Text("LIVE STUDIO")
                        .font(.caption.weight(.bold))
                        .tracking(1.1)
                }
                .foregroundStyle(.white.opacity(0.88))

                Text(canHost ? "Broadcast, invite, and save replays" : "Watch community streams")
                    .font(.title2.weight(.bold))
                    .foregroundStyle(.white)

                Text(canHost
                    ? "Go live with access controls, stage requests, and signed replay links."
                    : "Join live rooms from organizers, employers, and MindLoom creators.")
                    .font(.subheadline)
                    .foregroundStyle(.white.opacity(0.82))
                    .fixedSize(horizontal: false, vertical: true)

                if liveCount > 0 {
                    Label("\(liveCount) live now", systemImage: "record.circle")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(Capsule().fill(LivePalette.onAirGradient))
                }
            }
            .padding(18)
        }
        .frame(minHeight: 148)
    }
}

struct LiveModernStatCard: View {
    let title: String
    let value: String
    let detail: String
    let systemImage: String
    let tint: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: systemImage)
                    .font(.caption.weight(.bold))
                    .foregroundStyle(tint)
                Text(title)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
            }
            Text(value)
                .font(.title3.weight(.bold))
                .foregroundStyle(.primary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            Text(detail)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(2)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(Color(.secondarySystemGroupedBackground))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(tint.opacity(0.18), lineWidth: 1)
        )
    }
}

// MARK: - Discover

struct LiveModernSearchField: View {
    @Binding var text: String

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
            TextField("Search streams, hosts, or status", text: $text)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            if !text.isEmpty {
                Button {
                    text = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Color(.tertiarySystemGroupedBackground))
        )
    }
}

struct LiveFilterChip: View {
    let title: String
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(isSelected ? Color.white : Color.primary)
                .lineLimit(1)
                .minimumScaleFactor(0.82)
                .frame(maxWidth: .infinity, minHeight: 46)
                .background(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(isSelected ? AnyShapeStyle(LivePalette.accentGradient) : AnyShapeStyle(Color(.tertiarySystemGroupedBackground)))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .stroke(isSelected ? Color.clear : Color.primary.opacity(0.08), lineWidth: 1)
                )
        }
        .buttonStyle(.plain)
    }
}

struct LiveModernSectionHeader: View {
    let title: String
    let subtitle: String?

    init(_ title: String, subtitle: String? = nil) {
        self.title = title
        self.subtitle = subtitle
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.headline.weight(.bold))
            if let subtitle, !subtitle.isEmpty {
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct LiveModernChip: View {
    let title: String
    let systemImage: String
    var tint: Color = .secondary

    var body: some View {
        Label(title, systemImage: systemImage)
            .font(.caption2.weight(.semibold))
            .foregroundStyle(tint)
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(
                Capsule(style: .continuous)
                    .fill(tint.opacity(0.12))
            )
    }
}

struct LiveModernStatusPill: View {
    let title: String
    let isLive: Bool

    var body: some View {
        HStack(spacing: 5) {
            if isLive {
                Circle()
                    .fill(LivePalette.onAir)
                    .frame(width: 7, height: 7)
            }
            Text(title)
                .font(.caption2.weight(.bold))
        }
        .foregroundStyle(isLive ? LivePalette.onAir : .secondary)
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(
            Capsule(style: .continuous)
                .fill(isLive ? LivePalette.onAir.opacity(0.14) : Color.secondary.opacity(0.10))
        )
    }
}

struct LiveHostAvatarBadge: View {
    let name: String
    let isLive: Bool

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            Circle()
                .fill(
                    LinearGradient(
                        colors: [LivePalette.indigo.opacity(0.9), LivePalette.teal.opacity(0.8)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
                .frame(width: 48, height: 48)
                .overlay(
                    Text(initials(for: name))
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(.white)
                )
            if isLive {
                Circle()
                    .fill(LivePalette.onAirGradient)
                    .frame(width: 12, height: 12)
                    .overlay(Circle().stroke(Color(.systemBackground), lineWidth: 2))
            }
        }
    }

    private func initials(for name: String) -> String {
        let parts = name.split(separator: " ").filter { !$0.isEmpty }
        if parts.count >= 2 {
            return "\(parts[0].prefix(1))\(parts[1].prefix(1))".uppercased()
        }
        if let first = parts.first {
            return String(first.prefix(2)).uppercased()
        }
        return "?"
    }
}

struct LiveModernCard<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        content
            .padding(16)
            .background(
                RoundedRectangle(cornerRadius: LiveModernStyle.cardRadius, style: .continuous)
                    .fill(Color(.secondarySystemGroupedBackground))
            )
            .overlay(
                RoundedRectangle(cornerRadius: LiveModernStyle.cardRadius, style: .continuous)
                    .stroke(Color.primary.opacity(0.06), lineWidth: 1)
            )
    }
}

struct LiveAnimatedSessionPreview: View {
    let title: String
    let hostName: String
    let isLive: Bool
    let accent: Color

    @State private var animate = false

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [
                            accent.opacity(0.92),
                            LivePalette.indigo.opacity(0.75),
                            LivePalette.teal.opacity(0.7)
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )

            Circle()
                .fill(Color.white.opacity(0.16))
                .frame(width: 138, height: 138)
                .blur(radius: 4)
                .offset(x: animate ? 82 : 42, y: animate ? -48 : -24)

            Circle()
                .fill(Color.black.opacity(0.14))
                .frame(width: 112, height: 112)
                .blur(radius: 2)
                .offset(x: animate ? -26 : 8, y: animate ? 20 : 34)

            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .stroke(Color.white.opacity(0.12), lineWidth: 1)

            HStack(alignment: .bottom) {
                VStack(alignment: .leading, spacing: 6) {
                    LiveModernStatusPill(
                        title: isLive ? "LIVE PREVIEW" : "REPLAY PREVIEW",
                        isLive: isLive
                    )
                    Text(title)
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(.white)
                        .lineLimit(2)
                    Text(hostName)
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.82))
                        .lineLimit(1)
                }
                Spacer(minLength: 8)
                Image(systemName: isLive ? "dot.radiowaves.left.and.right" : "play.rectangle.fill")
                    .font(.title2.weight(.bold))
                    .foregroundStyle(.white.opacity(0.94))
            }
            .padding(14)
        }
        .frame(height: 138)
        .clipped()
        .onAppear {
            guard !animate else { return }
            withAnimation(.easeInOut(duration: 3.0).repeatForever(autoreverses: true)) {
                animate = true
            }
        }
    }
}

struct LiveModernSkeletonCard: View {
    @State private var shimmer = false

    var body: some View {
        LiveModernCard {
            VStack(alignment: .leading, spacing: 12) {
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(Color.primary.opacity(0.08))
                    .frame(height: 138)

                HStack(spacing: 10) {
                    Circle()
                        .fill(Color.primary.opacity(0.08))
                        .frame(width: 46, height: 46)
                    VStack(alignment: .leading, spacing: 8) {
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(Color.primary.opacity(0.08))
                            .frame(width: 150, height: 14)
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(Color.primary.opacity(0.06))
                            .frame(width: 96, height: 11)
                    }
                    Spacer()
                }

                HStack(spacing: 8) {
                    ForEach(0..<3, id: \.self) { _ in
                        Capsule(style: .continuous)
                            .fill(Color.primary.opacity(0.07))
                            .frame(width: 78, height: 26)
                    }
                }

                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Color.primary.opacity(0.08))
                    .frame(height: 44)
            }
            .overlay {
                LinearGradient(
                    colors: [
                        Color.clear,
                        Color.white.opacity(0.18),
                        Color.clear
                    ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
                .rotationEffect(.degrees(16))
                .offset(x: shimmer ? 220 : -220)
                .mask(
                    RoundedRectangle(cornerRadius: LiveModernStyle.cardRadius, style: .continuous)
                        .fill(Color.white)
                )
            }
        }
        .redacted(reason: .placeholder)
        .onAppear {
            guard !shimmer else { return }
            withAnimation(.linear(duration: 1.2).repeatForever(autoreverses: false)) {
                shimmer = true
            }
        }
    }
}

struct LiveModernPrimaryButton: View {
    let title: String
    let systemImage: String
    var tint: Color = LivePalette.accent
    var isLoading: Bool = false
    var isDisabled: Bool = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                if isLoading {
                    ProgressView()
                        .tint(.white)
                } else {
                    Image(systemName: systemImage)
                }
                Text(title)
                    .font(.subheadline.weight(.semibold))
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 13)
            .foregroundStyle(.white)
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(tint.gradient)
            )
        }
        .buttonStyle(.plain)
        .disabled(isLoading || isDisabled)
        .opacity(isDisabled ? 0.55 : 1)
    }
}

struct LiveModernSecondaryButton: View {
    let title: String
    let systemImage: String
    var tint: Color = .primary
    var isLoading: Bool = false
    var isDisabled: Bool = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if isLoading {
                    ProgressView()
                        .controlSize(.small)
                } else {
                    Image(systemName: systemImage)
                }
                Text(title)
                    .font(.caption.weight(.semibold))
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .foregroundStyle(tint)
            .background(
                Capsule(style: .continuous)
                    .fill(Color(.tertiarySystemGroupedBackground))
            )
        }
        .buttonStyle(.plain)
        .disabled(isLoading || isDisabled)
        .opacity(isDisabled ? 0.55 : 1)
    }
}

struct LiveStudioActionTile: View {
    let title: String
    let systemImage: String
    var tint: Color = .primary
    var isLoading: Bool = false
    var isDisabled: Bool = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 7) {
                if isLoading {
                    ProgressView()
                        .controlSize(.small)
                        .tint(tint)
                } else {
                    Image(systemName: systemImage)
                        .font(.headline.weight(.semibold))
                }

                Text(title)
                    .font(.caption.weight(.semibold))
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                    .minimumScaleFactor(0.8)
            }
            .foregroundStyle(tint)
            .frame(maxWidth: .infinity, minHeight: 70)
            .padding(.horizontal, 8)
            .padding(.vertical, 10)
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(tint.opacity(0.10))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .stroke(tint.opacity(0.20), lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
        .disabled(isLoading || isDisabled)
        .opacity(isDisabled ? 0.55 : 1)
    }
}

struct LiveGlassIconButton: View {
    let systemImage: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.subheadline.weight(.bold))
                .foregroundStyle(.white)
                .frame(width: 40, height: 40)
                .background(
                    Circle()
                        .fill(Color.black.opacity(0.48))
                        .overlay(Circle().stroke(Color.white.opacity(0.22), lineWidth: 1))
                )
        }
        .buttonStyle(.plain)
    }
}

struct LiveModernCapsuleButton: View {
    let title: String
    let systemImage: String
    var tint: Color = .white
    var isProminent: Bool = false
    var isLoading: Bool = false
    var isDisabled: Bool = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if isLoading {
                    ProgressView()
                        .tint(isProminent ? .white : tint)
                        .scaleEffect(0.85)
                } else {
                    Image(systemName: systemImage)
                        .font(.caption.weight(.bold))
                }
                Text(title)
                    .font(.caption.weight(.semibold))
                    .lineLimit(1)
            }
            .foregroundStyle(isProminent ? Color.white : tint)
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background {
                Capsule(style: .continuous)
                    .fill(isProminent ? AnyShapeStyle(tint.gradient) : AnyShapeStyle(Color.white.opacity(0.16)))
                    .overlay(
                        Capsule(style: .continuous)
                            .stroke(Color.white.opacity(isProminent ? 0 : 0.18), lineWidth: 1)
                    )
            }
        }
        .buttonStyle(.plain)
        .disabled(isDisabled || isLoading)
        .opacity(isDisabled ? 0.55 : 1)
    }
}

// MARK: - MindLoom feedback

struct LiveMindLoomSuccessToast: View {
    let message: String

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "sparkles")
                .font(.footnote.weight(.bold))
                .foregroundStyle(.yellow)
            Text(message)
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.white)
                .multilineTextAlignment(.leading)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Color.black.opacity(0.82))
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .stroke(Color.white.opacity(0.18), lineWidth: 1)
                )
        )
        .shadow(color: Color.black.opacity(0.22), radius: 10, x: 0, y: 4)
    }
}

// MARK: - Stream discovery

enum LiveStreamFormat {
    static func compactCount(_ value: Int) -> String {
        let number = Double(max(0, value))
        switch number {
        case 1_000_000...:
            return trimmed(number / 1_000_000) + "M"
        case 1_000...:
            return trimmed(number / 1_000) + "K"
        default:
            return "\(Int(number))"
        }
    }

    static func watchingLabel(_ count: Int?) -> String? {
        guard let count else { return nil }
        return "\(compactCount(count)) watching"
    }

    static func relative(_ date: Date?, now: Date = Date()) -> String? {
        guard let date else { return nil }
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .full
        return formatter.localizedString(for: date, relativeTo: now)
    }

    static func duration(from start: Date?, to end: Date?) -> String? {
        guard let start, let end else { return nil }
        let seconds = Int(end.timeIntervalSince(start))
        guard seconds > 0 else { return nil }
        let hours = seconds / 3600
        let minutes = (seconds % 3600) / 60
        let secs = seconds % 60
        if hours > 0 {
            return String(format: "%d:%02d:%02d", hours, minutes, secs)
        }
        return String(format: "%d:%02d", minutes, secs)
    }

    private static func trimmed(_ value: Double) -> String {
        let rounded = (value * 10).rounded() / 10
        if rounded == rounded.rounded() {
            return "\(Int(rounded))"
        }
        return String(format: "%.1f", rounded)
    }
}

struct LiveDiscoveryChipBar<Option: Hashable>: View {
    let options: [Option]
    let selection: Option
    let title: (Option) -> String
    let onSelect: (Option) -> Void

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(options, id: \.self) { option in
                    let isSelected = option == selection
                    Button {
                        onSelect(option)
                    } label: {
                        Text(title(option))
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(isSelected ? Color.white : Color.primary)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 8)
                            .background(
                                Capsule(style: .continuous)
                                    .fill(isSelected ? AnyShapeStyle(LivePalette.accentGradient) : AnyShapeStyle(Color(.tertiarySystemFill)))
                            )
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.vertical, 2)
        }
    }
}

struct LiveChannelAvatar: View {
    let name: String
    var size: CGFloat = 36
    var isLive: Bool = false

    var body: some View {
        Circle()
            .fill(
                LinearGradient(
                    colors: LiveStreamPalette.colors(for: name),
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            )
            .frame(width: size, height: size)
            .overlay(
                Text(initials)
                    .font(.system(size: size * 0.38, weight: .bold))
                    .foregroundStyle(.white)
            )
            .overlay(
                Circle()
                    .stroke(isLive ? AnyShapeStyle(LivePalette.onAirGradient) : AnyShapeStyle(Color.clear), lineWidth: 2)
                    .padding(-3)
            )
            .accessibilityHidden(true)
    }

    private var initials: String {
        let parts = name.split(separator: " ").filter { !$0.isEmpty }
        if parts.count >= 2 {
            return "\(parts[0].prefix(1))\(parts[1].prefix(1))".uppercased()
        }
        if let first = parts.first {
            return String(first.prefix(2)).uppercased()
        }
        return "?"
    }
}

enum LiveStreamPalette {
    private static let palettes: [[Color]] = [
        [Color(red: 0.98, green: 0.45, blue: 0.58), Color(red: 0.45, green: 0.27, blue: 0.86)],
        [Color(red: 0.20, green: 0.47, blue: 0.96), Color(red: 0.36, green: 0.20, blue: 0.75)],
        [Color(red: 0.06, green: 0.65, blue: 0.56), Color(red: 0.10, green: 0.33, blue: 0.55)],
        [Color(red: 0.99, green: 0.69, blue: 0.29), Color(red: 0.93, green: 0.36, blue: 0.53)],
        [Color(red: 0.55, green: 0.33, blue: 0.95), Color(red: 0.16, green: 0.20, blue: 0.53)],
        [Color(red: 0.12, green: 0.62, blue: 0.86), Color(red: 0.05, green: 0.36, blue: 0.40)]
    ]

    static func colors(for seed: String) -> [Color] {
        let hash = seed.unicodeScalars.reduce(UInt32(5381)) { ($0 &* 33) &+ $1.value }
        return palettes[Int(hash % UInt32(palettes.count))]
    }
}

struct LiveStreamThumbnail: View {
    let seed: String
    let title: String
    let hostName: String
    let isLive: Bool
    var durationText: String?
    var statusText: String?

    var body: some View {
        ZStack {
            LinearGradient(
                colors: LiveStreamPalette.colors(for: seed),
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )

            Image(systemName: isLive ? "dot.radiowaves.left.and.right" : "play.rectangle.fill")
                .font(.system(size: 120, weight: .bold))
                .foregroundStyle(.white.opacity(0.10))
                .offset(x: 70, y: 18)

            VStack(alignment: .leading, spacing: 8) {
                Spacer(minLength: 0)
                HStack(spacing: 10) {
                    LiveChannelAvatar(name: hostName, size: 34)
                    Text(title)
                        .font(.headline.weight(.heavy))
                        .foregroundStyle(.white)
                        .lineLimit(2)
                        .shadow(color: .black.opacity(0.25), radius: 4, y: 1)
                    Spacer(minLength: 0)
                }
            }
            .padding(14)
            .padding(.trailing, 70)
        }
        .aspectRatio(16 / 9, contentMode: .fit)
        .overlay(alignment: .bottomTrailing) {
            badge.padding(8)
        }
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    @ViewBuilder
    private var badge: some View {
        if isLive {
            HStack(spacing: 4) {
                Image(systemName: "dot.radiowaves.left.and.right")
                    .font(.caption2.weight(.bold))
                Text("LIVE")
                    .font(.caption.weight(.heavy))
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(Capsule(style: .continuous).fill(LivePalette.onAirGradient))
        } else if let text = durationText ?? statusText {
            Text(text)
                .font(.caption.weight(.bold).monospacedDigit())
                .foregroundStyle(.white)
                .padding(.horizontal, 6)
                .padding(.vertical, 3)
                .background(Capsule(style: .continuous).fill(LivePalette.ink.opacity(0.78)))
        }
    }
}

struct LiveStreamCard<MenuContent: View>: View {
    let seed: String
    let title: String
    let hostName: String
    let isLive: Bool
    let metadata: String
    var durationText: String?
    var statusText: String?
    let onTap: () -> Void
    @ViewBuilder let menu: MenuContent

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Button(action: onTap) {
                LiveStreamThumbnail(
                    seed: seed,
                    title: title,
                    hostName: hostName,
                    isLive: isLive,
                    durationText: durationText,
                    statusText: statusText
                )
            }
            .buttonStyle(.plain)

            HStack(alignment: .top, spacing: 12) {
                LiveChannelAvatar(name: hostName, size: 36, isLive: isLive)
                Button(action: onTap) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(title)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.primary)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                        Text(metadata)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .buttonStyle(.plain)

                Menu {
                    menu
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.subheadline.weight(.bold))
                        .rotationEffect(.degrees(90))
                        .foregroundStyle(.primary)
                        .frame(width: 32, height: 32)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("More options")
            }
        }
        .accessibilityElement(children: .contain)
    }
}

struct LiveShelfHeader: View {
    let title: String
    var systemImage: String?
    var tint: Color = .primary
    var trailing: String?

    var body: some View {
        HStack(spacing: 8) {
            if let systemImage {
                Image(systemName: systemImage)
                    .font(.headline.weight(.bold))
                    .foregroundStyle(tint)
            }
            Text(title)
                .font(.title3.weight(.bold))
            Spacer(minLength: 8)
            if let trailing {
                Text(trailing)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
            }
        }
    }
}
