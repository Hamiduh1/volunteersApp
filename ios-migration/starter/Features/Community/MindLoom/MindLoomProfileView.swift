import SwiftUI
import FirebaseCore

private enum MindLoomProfileThreadMode: String, CaseIterable, Identifiable {
    case grid = "Grid"
    case feed = "Feed"

    var id: String { rawValue }
}

struct MindLoomProfileView: View {
    let authorId: String
    let currentUserId: String
    let currentUser: AppSessionUser?
    @Environment(\.dismiss) private var dismiss
    @StateObject private var viewModel = MindLoomProfileViewModel()
    @State private var activeMediaStartIndex: Int?
    @State private var threadMode: MindLoomProfileThreadMode = .grid

    init(authorId: String, currentUserId: String, currentUser: AppSessionUser? = nil) {
        self.authorId = authorId
        self.currentUserId = currentUserId
        self.currentUser = currentUser
    }

    private var isSelf: Bool {
        authorId == currentUserId
    }

    private var profileTitle: String {
        let rawName = (viewModel.summary?.authorName ?? "Creator")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return rawName.isEmpty ? "Creator" : rawName
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 12) {
                if let status = viewModel.statusMessage, !status.isEmpty {
                    statusBanner(status)
                }

                if let summary = viewModel.summary {
                    profileHeader(summary)
                    postsSection
                } else if viewModel.isLoading {
                    MindLoomProfileCard {
                        HStack(spacing: 10) {
                            ProgressView()
                            Text("Loading profile...")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.vertical, 8)
                    }
                } else {
                    MindLoomProfileCard {
                        VStack(spacing: 14) {
                            Image(systemName: "wifi.exclamationmark")
                                .font(.title2)
                                .foregroundStyle(.orange.opacity(0.9))
                            Text("We couldn’t load this profile.")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.white)
                                .multilineTextAlignment(.center)
                            if let err = viewModel.errorMessage, !err.isEmpty {
                                Text(err)
                                    .font(.caption)
                                    .foregroundStyle(.white.opacity(0.72))
                                    .multilineTextAlignment(.center)
                            }
                            Button {
                                Task { await viewModel.refresh(authorId: authorId, currentUserId: currentUserId) }
                            } label: {
                                Text("Try again")
                                    .font(.subheadline.weight(.semibold))
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 10)
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(.cyan)
                        }
                        .frame(maxWidth: .infinity, minHeight: 140)
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 12)
            .padding(.bottom, 24)
        }
        .background(
            LinearGradient(
                colors: [
                    Color.black,
                    Color(red: 0.03, green: 0.05, blue: 0.10)
                ],
                startPoint: .top,
                endPoint: .bottom
            )
            .ignoresSafeArea()
        )
        .navigationTitle(isSelf ? "My MindLoom" : "Profile")
        .navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden(true)
        .toolbarColorScheme(.dark, for: .navigationBar)
        .toolbarBackground(Color.black.opacity(0.96), for: .navigationBar)
        .toolbarBackground(.visible, for: .navigationBar)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button {
                    dismiss()
                } label: {
                    Image(systemName: "chevron.left")
                        .font(.body.weight(.semibold))
                        .foregroundStyle(.white)
                }
                .accessibilityLabel("Back")
            }
        }
        .preferredColorScheme(.dark)
        .task { await viewModel.refresh(authorId: authorId, currentUserId: currentUserId) }
        .refreshable { await viewModel.refresh(authorId: authorId, currentUserId: currentUserId) }
        .alert(
            "Error",
            isPresented: Binding(
                get: { viewModel.errorMessage != nil },
                set: { if !$0 { viewModel.errorMessage = nil } }
            )
        ) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(viewModel.errorMessage ?? "Unknown error")
        }
        .fullScreenCover(
            isPresented: Binding(
                get: { activeMediaStartIndex != nil },
                set: { if !$0 { activeMediaStartIndex = nil } }
            )
        ) {
            if let activeMediaStartIndex {
                MindLoomCreatorMediaViewer(
                    posts: viewModel.mediaThreadPosts,
                    startIndex: activeMediaStartIndex,
                    creatorName: profileTitle
                )
            }
        }
    }

    @ViewBuilder
    private func profileHeader(_ summary: MindLoomProfileSummary) -> some View {
        MindLoomProfileCard {
            VStack(spacing: 12) {
                profileAvatar(urlString: summary.authorProfileUrl)

                Text(summary.authorName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "User" : summary.authorName)
                    .font(.title3.weight(.bold))

                Text(sanitizedHandle(summary: summary))
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.white.opacity(0.72))

                if isSelf {
                    Text("This is your creator profile.")
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.72))
                }

                HStack(spacing: 10) {
                    statCard("Followers", value: max(0, summary.followersCount), tint: .blue)
                    statCard("Following", value: max(0, summary.followingCount), tint: .mint)
                    statCard("Likes", value: max(0, summary.likesCount), tint: .orange)
                }

                if !isSelf {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            Button(viewModel.isFollowing ? "Unfollow" : "Follow") {
                                Task { await viewModel.toggleFollow(authorId: authorId, currentUserId: currentUserId) }
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(viewModel.isFollowing ? .gray : .blue)
                            .disabled(viewModel.isFollowUpdating)

                            if let currentUser {
                                Button("Message") {
                                    Task { await viewModel.sendChatInvitation(currentUser: currentUser, authorId: authorId) }
                                }
                                .buttonStyle(.bordered)
                            }

                            ShareLink(item: shareProfileText(summary: summary)) {
                                Label("Share", systemImage: "square.and.arrow.up")
                            }
                            .buttonStyle(.bordered)
                        }
                        .padding(.vertical, 2)
                    }

                    if viewModel.isFollowUpdating {
                        ProgressView()
                            .controlSize(.small)
                            .tint(.white)
                    }
                } else {
                    ShareLink(item: shareProfileText(summary: summary)) {
                        Label("Share profile", systemImage: "square.and.arrow.up")
                    }
                    .buttonStyle(.bordered)
                }
            }
            .frame(maxWidth: .infinity)
        }
    }

    @ViewBuilder
    private var postsSection: some View {
        MindLoomProfileCard {
            VStack(alignment: .leading, spacing: 12) {
                Text("Media")
                    .font(.headline.weight(.semibold))
                    .foregroundStyle(.white)

                Picker("Layout", selection: $threadMode) {
                    ForEach(MindLoomProfileThreadMode.allCases) { mode in
                        Text(mode.rawValue).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                .tint(.cyan)

                if viewModel.isLoading && viewModel.mediaThreadPosts.isEmpty {
                    HStack(spacing: 10) {
                        ProgressView()
                        Text("Loading posts...")
                            .font(.subheadline)
                            .foregroundStyle(.white.opacity(0.72))
                    }
                } else if viewModel.mediaThreadPosts.isEmpty {
                    Text("No photo/video thread content yet.")
                        .font(.subheadline)
                        .foregroundStyle(.white.opacity(0.72))
                        .frame(maxWidth: .infinity, minHeight: 120)
                } else {
                    if threadMode == .grid {
                        let columns = Array(repeating: GridItem(.flexible(), spacing: 8), count: 3)
                        LazyVGrid(columns: columns, spacing: 8) {
                            ForEach(Array(viewModel.mediaThreadPosts.enumerated()), id: \.element.mindLoomStableRowId) { index, post in
                                gridPostTile(post)
                                    .accessibilityLabel("Post \(index + 1), open media viewer")
                                    .onTapGesture {
                                        activeMediaStartIndex = index
                                    }
                            }
                        }
                    } else {
                        LazyVStack(spacing: 10) {
                            ForEach(viewModel.mediaThreadPosts) { post in
                                feedPostCard(post)
                            }
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func feedPostCard(_ post: MindLoomPostRecord) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if let text = post.text?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty {
                Text(text)
                    .font(.body)
                    .foregroundStyle(.white)
            }

            postMediaView(post, height: 190)

            HStack(spacing: 10) {
                statChip("\((post.likes ?? []).count) likes", tint: .pink)
                statChip("\(post.commentsCount ?? 0) comments", tint: .blue)
                Spacer(minLength: 0)
                if let ts = post.timestamp?.dateValue() {
                    Text(ts.formatted(date: .abbreviated, time: .shortened))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Color.white.opacity(0.07))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(Color.white.opacity(0.14), lineWidth: 1)
        )
    }

    @ViewBuilder
    private func gridPostTile(_ post: MindLoomPostRecord) -> some View {
        let mediaType = (post.mediaType ?? "").uppercased()
        let mediaUrlText = (post.mediaUrl ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let mediaURL = URL(string: mediaUrlText)

        ZStack(alignment: .bottomLeading) {
            if mediaType == "IMAGE", let mediaURL {
                AsyncImage(url: mediaURL) { phase in
                    switch phase {
                    case .success(let image):
                        image.resizable().scaledToFill()
                    default:
                        Color.white.opacity(0.08)
                            .overlay(
                                Image(systemName: "photo")
                                    .foregroundStyle(.white.opacity(0.75))
                            )
                    }
                }
            } else {
                LinearGradient(
                    colors: [Color.cyan.opacity(0.22), Color.indigo.opacity(0.35)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
                .overlay(
                    Image(systemName: mediaType == "VIDEO" ? "video.fill" : "doc.fill")
                        .font(.title3)
                        .foregroundStyle(.white.opacity(0.84))
                )
            }

            LinearGradient(
                colors: [Color.clear, Color.black.opacity(0.62)],
                startPoint: .top,
                endPoint: .bottom
            )

            HStack(spacing: 6) {
                Image(systemName: "heart.fill")
                    .font(.caption2)
                Text("\((post.likes ?? []).count)")
                    .font(.caption2.weight(.semibold))
            }
            .foregroundStyle(.white)
            .padding(8)
        }
        .frame(height: 120)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    @ViewBuilder
    private func postMediaView(_ post: MindLoomPostRecord, height: CGFloat) -> some View {
        let type = (post.mediaType ?? "").uppercased()
        let urlText = (post.mediaUrl ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if !urlText.isEmpty, let url = URL(string: urlText) {
            if type == "IMAGE" {
                AsyncImage(url: url) { phase in
                    switch phase {
                    case .success(let image):
                        image.resizable().scaledToFill()
                    case .empty:
                        ProgressView()
                    default:
                        Image(systemName: "photo")
                            .foregroundStyle(.secondary)
                    }
                }
                .frame(height: height)
                .frame(maxWidth: .infinity)
                .clipShape(RoundedRectangle(cornerRadius: 12))
            } else if type == "VIDEO" {
                Link(destination: url) {
                    Label("Open Video", systemImage: "video.fill")
                        .font(.subheadline.weight(.semibold))
                }
            } else if type == "DOCUMENT" {
                Link(destination: url) {
                    Label("Open Document", systemImage: "doc.fill")
                        .font(.subheadline.weight(.semibold))
                }
            }
        }
    }

    @ViewBuilder
    private func profileAvatar(urlString: String?) -> some View {
        if let urlString, let url = URL(string: urlString), !urlString.isEmpty {
            AsyncImage(url: url) { phase in
                switch phase {
                case .success(let image):
                    image.resizable().scaledToFill()
                default:
                    Circle()
                        .fill(Color.white.opacity(0.12))
                        .overlay(
                            Image(systemName: "person.fill")
                                .foregroundStyle(.white.opacity(0.75))
                        )
                }
            }
            .frame(width: 86, height: 86)
            .clipShape(Circle())
            .overlay(Circle().stroke(Color.white.opacity(0.28), lineWidth: 2))
        } else {
            Circle()
                .fill(Color.white.opacity(0.12))
                .frame(width: 86, height: 86)
                .overlay(
                    Image(systemName: "person.fill")
                        .font(.title2)
                        .foregroundStyle(.white.opacity(0.75))
                )
                .overlay(Circle().stroke(Color.white.opacity(0.28), lineWidth: 2))
        }
    }

    @ViewBuilder
    private func statCard(_ label: String, value: Int, tint: Color) -> some View {
        VStack(spacing: 2) {
            Text("\(value)")
                .font(.subheadline.weight(.bold))
                .foregroundStyle(tint)
            Text(label)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(tint.opacity(0.9))
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(tint.opacity(0.12))
        )
    }

    @ViewBuilder
    private func statChip(_ text: String, tint: Color) -> some View {
            Text(text)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(tint)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(Capsule().fill(tint.opacity(0.12)))
    }

    @ViewBuilder
    private func statusBanner(_ message: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "checkmark.seal.fill")
                .foregroundStyle(.green)
            Text(message)
                .font(.footnote)
                .foregroundStyle(.white.opacity(0.86))
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color.green.opacity(0.16))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(Color.green.opacity(0.35), lineWidth: 1)
        )
    }

    private func shareProfileText(summary: MindLoomProfileSummary) -> String {
        "Check out \(summary.authorName) on MindLoom."
    }

}

private extension MindLoomPostRecord {
    /// Stable identity for grid lists when Firestore document id is missing.
    var mindLoomStableRowId: String {
        if let id, !id.isEmpty { return id }
        let author = authorId ?? ""
        let media = (mediaUrl ?? "").prefix(64)
        let sec = timestamp?.seconds ?? 0
        let nano = timestamp?.nanoseconds ?? 0
        return "\(author)|\(media)|\(sec)_\(nano)"
    }
}

extension MindLoomProfileView {
    private func sanitizedHandle(summary: MindLoomProfileSummary) -> String {
        let base = summary.authorName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? summary.authorId
            : summary.authorName
        var handle = ""
        var lastWasUnderscore = false

        for char in base.lowercased() {
            if char.isLetter || char.isNumber {
                handle.append(char)
                lastWasUnderscore = false
            } else if !lastWasUnderscore {
                handle.append("_")
                lastWasUnderscore = true
            }
        }

        let cleaned = handle.trimmingCharacters(in: CharacterSet(charactersIn: "_"))
        if cleaned.isEmpty {
            return "@user"
        }
        return "@\(cleaned)"
    }
}

private struct MindLoomViewerChromeTapModifier: ViewModifier {
    let mediaType: String
    let onToggle: () -> Void

    func body(content: Content) -> some View {
        Group {
            if mediaType == "VIDEO" {
                content.onLongPressGesture(minimumDuration: 0.42, perform: onToggle)
            } else {
                content.onTapGesture(perform: onToggle)
            }
        }
    }
}

private struct MindLoomCreatorMediaViewer: View {
    let posts: [MindLoomPostRecord]
    let creatorName: String
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @State private var selection: Int
    @State private var viewerChromeVisible = true
    @State private var viewerChromeHideToken = UUID()

    init(posts: [MindLoomPostRecord], startIndex: Int, creatorName: String) {
        self.posts = posts
        self.creatorName = creatorName
        let clamped = max(0, min(startIndex, max(0, posts.count - 1)))
        _selection = State(initialValue: clamped)
    }

    private func bumpViewerChromeIdle() {
        viewerChromeHideToken = UUID()
    }

    private func revealViewerChrome() {
        withAnimation(.easeOut(duration: 0.2)) {
            viewerChromeVisible = true
        }
        bumpViewerChromeIdle()
    }

    var body: some View {
        GeometryReader { screenProxy in
            ZStack {
                Color.black.ignoresSafeArea()

                if posts.isEmpty {
                    VStack(spacing: 10) {
                        Image(systemName: "photo.on.rectangle.angled")
                            .font(.title2)
                            .foregroundStyle(.white.opacity(0.8))
                        Text("No photo/video thread content yet.")
                            .font(.subheadline)
                            .foregroundStyle(.white.opacity(0.86))
                    }
                } else {
                    MindLoomProfileVerticalPager(
                        count: posts.count,
                        selection: $selection
                    ) { index in
                        mediaPage(posts[index], canvasSize: screenProxy.size)
                    }
                    .ignoresSafeArea()
                }

                Group {
                    if viewerChromeVisible {
                        VStack(spacing: 10) {
                            ZStack(alignment: .top) {
                                LinearGradient(
                                    colors: [Color.black.opacity(0.42), Color.black.opacity(0.14), Color.clear],
                                    startPoint: .top,
                                    endPoint: .bottom
                                )
                                .frame(height: 100)
                                .allowsHitTesting(false)

                                HStack(alignment: .center) {
                                    Button {
                                        dismiss()
                                    } label: {
                                        Image(systemName: "chevron.left")
                                            .font(.subheadline.weight(.bold))
                                            .foregroundStyle(.white)
                                            .frame(width: 36, height: 36)
                                            .background(Circle().fill(Color.black.opacity(0.42)))
                                    }
                                    .buttonStyle(.plain)
                                    .accessibilityLabel("Back")

                                    Spacer()

                                    Text("\(selection + 1)/\(posts.count)")
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(.white)
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 6)
                                        .background(Capsule().fill(Color.black.opacity(0.42)))
                                }
                                .padding(.horizontal, 14)
                                .padding(.top, screenProxy.safeAreaInsets.top + 8)
                            }

                            Text("Swipe up or down to browse")
                                .font(.caption2.weight(.medium))
                                .foregroundStyle(.white.opacity(0.72))

                            Spacer(minLength: 0)
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                        .transition(.move(edge: .top).combined(with: .opacity))
                    } else {
                        VStack(alignment: .leading, spacing: 0) {
                            HStack(spacing: 10) {
                                Button {
                                    dismiss()
                                } label: {
                                    Image(systemName: "chevron.left")
                                        .font(.subheadline.weight(.bold))
                                        .foregroundStyle(.white)
                                        .frame(width: 40, height: 40)
                                        .background(Circle().fill(Color.black.opacity(0.48)))
                                        .overlay(Circle().stroke(Color.white.opacity(0.14), lineWidth: 1))
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel("Back")

                                Text("\(selection + 1)/\(max(posts.count, 1))")
                                    .font(.caption2.weight(.bold))
                                    .foregroundStyle(.white.opacity(0.9))
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 6)
                                    .background(Capsule().fill(Color.black.opacity(0.45)))

                                Spacer(minLength: 0)
                            }
                            .padding(.top, screenProxy.safeAreaInsets.top + 8)
                            .padding(.horizontal, 14)

                            Spacer(minLength: 0)
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                        .transition(.opacity)
                    }
                }
                .animation(.easeInOut(duration: 0.26), value: viewerChromeVisible)
            }
            .task(id: viewerChromeHideToken) {
                guard viewerChromeVisible, !posts.isEmpty else { return }
                try? await Task.sleep(nanoseconds: 2_900_000_000)
                guard !Task.isCancelled else { return }
                await MainActor.run {
                    withAnimation(.easeInOut(duration: 0.32)) {
                        viewerChromeVisible = false
                    }
                }
            }
            .onChange(of: selection) { _, _ in
                if viewerChromeVisible {
                    bumpViewerChromeIdle()
                }
            }
        }
    }

    @ViewBuilder
    private func mediaPage(_ post: MindLoomPostRecord, canvasSize: CGSize) -> some View {
        let mediaType = (post.mediaType ?? "").trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        let mediaUrlText = (post.mediaUrl ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let mediaURL = URL(string: mediaUrlText)
        let timestampText = post.timestamp?.dateValue().formatted(date: .abbreviated, time: .shortened) ?? "--"

        ZStack(alignment: .bottomLeading) {
            Group {
                if mediaType == "IMAGE", let mediaURL {
                    AsyncImage(url: mediaURL) { phase in
                        switch phase {
                        case .success(let image):
                            ZStack {
                                Color.black
                                image
                                    .resizable()
                                    .scaledToFit()
                                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                            }
                        case .empty:
                            ZStack {
                                LinearGradient(
                                    colors: [Color.black.opacity(0.85), Color.blue.opacity(0.35)],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                )
                                ProgressView()
                                    .tint(.white)
                            }
                        default:
                            fallbackMediaBackground(mediaType: mediaType)
                        }
                    }
                } else {
                    fallbackMediaBackground(mediaType: mediaType)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(Rectangle())
            .modifier(MindLoomViewerChromeTapModifier(mediaType: mediaType) {
                withAnimation(.easeInOut(duration: 0.22)) {
                    viewerChromeVisible.toggle()
                }
                bumpViewerChromeIdle()
            })

            if viewerChromeVisible, (mediaType == "VIDEO" || mediaType == "DOCUMENT"), let mediaURL {
                VStack {
                    Spacer()
                    HStack {
                        Spacer()
                        Button {
                            bumpViewerChromeIdle()
                            openURL(mediaURL)
                        } label: {
                            Label(mediaType == "VIDEO" ? "Open Video" : "Open Document", systemImage: mediaType == "VIDEO" ? "play.fill" : "doc.text.fill")
                                .font(.caption.weight(.semibold))
                                .padding(.horizontal, 12)
                                .padding(.vertical, 8)
                                .foregroundStyle(.white)
                                .background(Capsule().fill(Color.black.opacity(0.55)))
                        }
                        .buttonStyle(.plain)
                        Spacer()
                    }
                    Spacer()
                        .frame(height: 140)
                }
            }

            LinearGradient(
                colors: viewerChromeVisible
                    ? [Color.clear, Color.black.opacity(0.12), Color.black.opacity(0.62)]
                    : [Color.clear, Color.black.opacity(0.02), Color.black.opacity(0.12)],
                startPoint: .top,
                endPoint: .bottom
            )
            .allowsHitTesting(false)

            if viewerChromeVisible {
                VStack(alignment: .leading, spacing: 8) {
                    Text(creatorName)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.white)

                    HStack(spacing: 8) {
                        Label(mediaType.isEmpty ? "MEDIA" : mediaType, systemImage: mediaGlyph(for: mediaType))
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.white.opacity(0.95))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(Capsule().fill(Color.white.opacity(0.20)))

                        Text(timestampText)
                            .font(.caption2)
                            .foregroundStyle(.white.opacity(0.80))
                    }

                    if let text = post.text?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty {
                        Text(text)
                            .font(.footnote)
                            .foregroundStyle(.white.opacity(0.92))
                            .lineLimit(5)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, max(20, canvasSize.height * 0.05))
                .transition(.opacity.combined(with: .move(edge: .bottom)))
            }
        }
        .frame(width: canvasSize.width, height: canvasSize.height)
        .clipped()
        .animation(.easeInOut(duration: 0.22), value: viewerChromeVisible)
    }

    @ViewBuilder
    private func fallbackMediaBackground(mediaType: String) -> some View {
        LinearGradient(
            colors: [
                Color(red: 0.09, green: 0.11, blue: 0.18),
                Color(red: 0.12, green: 0.30, blue: 0.43),
                Color(red: 0.06, green: 0.24, blue: 0.36)
            ],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
        .overlay {
            VStack(spacing: 10) {
                Image(systemName: mediaGlyph(for: mediaType))
                    .font(.title)
                    .foregroundStyle(.white.opacity(0.92))
                Text(mediaType == "VIDEO" ? "Video Post" : "Document Post")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.white.opacity(0.82))
            }
        }
    }

    private func mediaGlyph(for mediaType: String) -> String {
        switch mediaType {
        case "VIDEO": return "video.fill"
        case "DOCUMENT": return "doc.fill"
        default: return "photo.fill"
        }
    }
}

private struct MindLoomProfileVerticalPager<Page: View>: View {
    let count: Int
    @Binding var selection: Int
    @ViewBuilder let page: (Int) -> Page

    var body: some View {
        GeometryReader { proxy in
            TabView(selection: $selection) {
                ForEach(0..<count, id: \.self) { index in
                    page(index)
                        .rotationEffect(.degrees(90))
                        .frame(width: proxy.size.width, height: proxy.size.height)
                        .tag(index)
                }
            }
            .frame(width: proxy.size.height, height: proxy.size.width)
            .rotationEffect(.degrees(-90), anchor: .topLeading)
            .offset(x: 0, y: proxy.size.height)
            .tabViewStyle(.page(indexDisplayMode: .never))
        }
    }
}

private struct MindLoomProfileCard<Content: View>: View {
    @ViewBuilder private let content: Content

    init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    var body: some View {
        VStack { content }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(14)
            .background(Color.white.opacity(0.07))
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .stroke(Color.white.opacity(0.14), lineWidth: 1)
            )
    }
}
