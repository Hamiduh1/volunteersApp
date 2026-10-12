import SwiftUI

struct DatePhotoDiscoverTile: View {
    let imageURL: String
    let name: String
    let accent: Color

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            datePhotoTileContent

            LinearGradient(
                colors: [Color.clear, Color.black.opacity(0.72)],
                startPoint: .center,
                endPoint: .bottom
            )
            .allowsHitTesting(false)

            Text(name)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.white.opacity(0.95))
                .lineLimit(2)
                .padding(8)
        }
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(accent.opacity(0.18), lineWidth: 1)
        )
    }

    @ViewBuilder
    private var datePhotoTileContent: some View {
        DateHubCachedRemoteImage(
            urlString: imageURL,
            contentMode: .fill,
            accessibilityLabel: "\(name) photo"
        )
        .frame(maxWidth: .infinity)
        .aspectRatio(1, contentMode: .fit)
        .clipped()
    }

    private var photoFallback: some View {
        ZStack {
            Color(uiColor: .tertiarySystemFill)
            Image(systemName: "person.fill")
                .foregroundStyle(.secondary)
        }
        .aspectRatio(1, contentMode: .fit)
    }
}

struct DatingCompactProfileCard: View {
    let profile: DatingProfileRecord
    let isMine: Bool
    let badge: String?

    var body: some View {
        HStack(spacing: 12) {
            avatar
                .frame(width: 84, height: 108)
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))

            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    if let badge {
                        Text(badge)
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(Capsule().fill(Color.pink))
                    }
                    if let posted = profile.relativePostedLabel {
                        Text(posted)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }

                Text(profile.nameWithAge)
                    .font(.headline.weight(.semibold))
                    .lineLimit(1)

                if !profile.country.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Label(profile.country, systemImage: "mappin.and.ellipse")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                Text(profile.bio.isEmpty ? "No bio yet" : profile.bio)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)

                Label("\(profile.normalizedImageURLs.count) photos", systemImage: "photo.on.rectangle.angled")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.pink)
            }

            Spacer(minLength: 0)

            Image(systemName: "chevron.right")
                .font(.caption.weight(.bold))
                .foregroundStyle(.tertiary)
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(.ultraThinMaterial)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(Color.white.opacity(0.16), lineWidth: 1)
        )
    }

    @ViewBuilder
    private var avatar: some View {
        if let first = profile.normalizedImageURLs.first {
            DateHubCachedRemoteImage(
                urlString: first,
                contentMode: .fill,
                accessibilityLabel: "\(profile.displayName) profile photo"
            )
        } else {
            initialsAvatar
        }
    }

    private var initialsAvatar: some View {
        ZStack {
            LinearGradient(
                colors: [Color.pink.opacity(0.85), Color.purple.opacity(0.7)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            Text(profile.profileInitials)
                .font(.headline.weight(.bold))
                .foregroundStyle(.white)
        }
    }
}

struct DatingLoopInviteActionButton: View {
    let inviteState: DatingLoopInviteState
    let isSending: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                if isSending {
                    ProgressView()
                        .controlSize(.small)
                } else {
                    Image(systemName: inviteState.actionIconName)
                }
                Text(isSending ? "Sending..." : inviteState.actionTitle)
                    .fontWeight(.semibold)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 4)
        }
        .buttonStyle(.borderedProminent)
        .buttonBorderShape(.capsule)
        .tint(inviteState.isAccepted ? .green : .pink)
        .disabled(!inviteState.isActionEnabled || isSending)
    }
}

struct BlindDateInviteActionButton: View {
    let inviteState: BlindDateInviteState
    let isSending: Bool
    var canSend: Bool = true
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                if isSending {
                    ProgressView()
                        .controlSize(.small)
                }
                Text(isSending ? "Sending..." : inviteState.actionTitle)
            }
            .frame(maxWidth: .infinity)
        }
        .buttonStyle(.borderedProminent)
        .tint(inviteState.isAccepted ? .green : .purple)
        .disabled(!canSend || !inviteState.isActionEnabled || isSending)
    }
}

struct DatingProfileCompletenessRing: View {
    let completeness: DatingProfileCompleteness
    var tint: Color = .pink

    var body: some View {
        HStack(spacing: 14) {
            ZStack {
                Circle()
                    .stroke(tint.opacity(0.15), lineWidth: 6)
                Circle()
                    .trim(from: 0, to: completeness.fraction)
                    .stroke(tint, style: StrokeStyle(lineWidth: 6, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                Text(completeness.percentLabel)
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(tint)
            }
            .frame(width: 52, height: 52)

            VStack(alignment: .leading, spacing: 4) {
                Text("Profile completeness")
                    .font(.subheadline.weight(.semibold))
                if completeness.missingSteps.isEmpty {
                    Text("Your profile is ready to be discovered.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    Text("Next: \(completeness.missingSteps.first ?? "")")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 0)
        }
    }
}

struct BlindDateCompactProfileCard: View {
    let profile: BlindDateProfileRecord
    let badge: String?

    var body: some View {
        HStack(spacing: 12) {
            avatar
                .frame(width: 76, height: 76)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))

            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    if let badge {
                        Text(badge)
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(Capsule().fill(Color.purple))
                    }
                    if let posted = profile.relativePostedLabel {
                        Text(posted)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }

                Text(profile.displayName)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)

                Text(profile.bio.isEmpty ? "No bio yet" : profile.bio)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)

                Label("\(profile.normalizedMediaURLs.count) photos", systemImage: "sparkles")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.purple)
            }

            Spacer(minLength: 0)

            Image(systemName: "chevron.right")
                .font(.caption.weight(.bold))
                .foregroundStyle(.tertiary)
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(.ultraThinMaterial)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(Color.white.opacity(0.16), lineWidth: 1)
        )
    }

    @ViewBuilder
    private var avatar: some View {
        if let first = profile.normalizedMediaURLs.first {
            DateHubCachedRemoteImage(
                urlString: first,
                contentMode: .fill,
                accessibilityLabel: "\(profile.displayName) profile photo"
            )
        } else {
            initialsAvatar
        }
    }

    private var initialsAvatar: some View {
        ZStack {
            LinearGradient(
                colors: [Color.purple.opacity(0.85), Color.indigo.opacity(0.7)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            Text(profile.profileInitials)
                .font(.headline.weight(.bold))
                .foregroundStyle(.white)
        }
    }
}

struct DatePhotoGalleryContext: Identifiable {
    let id = UUID()
    let urls: [String]
    let startIndex: Int
    let title: String
}

struct DatePhotoGalleryView: View {
    let urls: [String]
    let startIndex: Int
    let title: String
    let onClose: () -> Void

    @State private var selection: Int
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(urls: [String], startIndex: Int, title: String, onClose: @escaping () -> Void) {
        self.urls = urls
        self.startIndex = min(max(0, startIndex), max(0, urls.count - 1))
        self.title = title
        self.onClose = onClose
        _selection = State(initialValue: min(max(0, startIndex), max(0, urls.count - 1)))
    }

    var body: some View {
        NavigationStack {
            ZStack {
                Color.black.ignoresSafeArea()
                if urls.isEmpty {
                    Text("No photos")
                        .foregroundStyle(.white)
                } else if reduceMotion {
                    galleryPage(urls[selection])
                } else {
                    TabView(selection: $selection) {
                        ForEach(Array(urls.enumerated()), id: \.offset) { index, url in
                            galleryPage(url)
                                .tag(index)
                        }
                    }
                    .tabViewStyle(.page(indexDisplayMode: urls.count > 1 ? .always : .never))
                }
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbarBackground(Color.black.opacity(0.35), for: .navigationBar)
            .toolbarColorScheme(.dark, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        onClose()
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "chevron.backward")
                            Text(title)
                                .lineLimit(1)
                        }
                        .foregroundStyle(.white)
                    }
                }
                ToolbarItem(placement: .principal) {
                    if urls.count > 1 {
                        Text("\(selection + 1) / \(urls.count)")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.white.opacity(0.9))
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func galleryPage(_ url: String) -> some View {
        if let resolved = DateHubPresentationSupport.resolveDisplayURL(url) {
            AsyncImage(url: resolved) { phase in
                switch phase {
                case .success(let image):
                    image
                        .resizable()
                        .scaledToFit()
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                default:
                    ProgressView()
                        .tint(.white)
                }
            }
        } else {
            Image(systemName: "photo")
                .foregroundStyle(.white.opacity(0.7))
        }
    }
}

struct DateDiscoverSkeletonGrid: View {
    private let columns = Array(repeating: GridItem(.flexible(), spacing: 6), count: 3)
    @State private var isAnimating = false

    var body: some View {
        LazyVGrid(columns: columns, spacing: 6) {
            ForEach(0..<9, id: \.self) { _ in
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Color.white.opacity(0.10))
                    .aspectRatio(1, contentMode: .fit)
                    .overlay(shimmerOverlay.mask(RoundedRectangle(cornerRadius: 10, style: .continuous)))
            }
        }
        .onAppear { isAnimating = true }
        .accessibilityHidden(true)
    }

    private var shimmerOverlay: some View {
        GeometryReader { proxy in
            let width = max(1, proxy.size.width)
            LinearGradient(
                colors: [
                    Color.white.opacity(0.0),
                    Color.white.opacity(0.18),
                    Color.white.opacity(0.0)
                ],
                startPoint: .top,
                endPoint: .bottom
            )
            .rotationEffect(.degrees(18))
            .offset(x: isAnimating ? width * 1.2 : -width * 1.2)
            .animation(.linear(duration: 1.15).repeatForever(autoreverses: false), value: isAnimating)
        }
        .allowsHitTesting(false)
        .blendMode(.plusLighter)
    }
}
