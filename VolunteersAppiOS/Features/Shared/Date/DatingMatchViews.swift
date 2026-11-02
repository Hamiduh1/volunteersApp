import SwiftUI

struct DatingChatRoute: Identifiable, Hashable {
    let id: String
}

struct DatingMatchView: View {
    let match: DatingMatchCelebration
    let myProfile: DatingProfileRecord?
    var hasActiveBlindPass = false
    let onSendMessage: () -> Void
    let onKeepSwiping: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var appeared = false

    var body: some View {
        ZStack {
            LinearGradient(
                colors: [
                    Color(red: 0.98, green: 0.27, blue: 0.47),
                    Color(red: 0.62, green: 0.20, blue: 0.62),
                    Color(red: 0.25, green: 0.13, blue: 0.45)
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            .ignoresSafeArea()

            floatingHearts

            VStack(spacing: 28) {
                Spacer(minLength: 0)

                VStack(spacing: 10) {
                    Text("It's a Match!")
                        .font(.system(size: 46, weight: .heavy, design: .rounded))
                        .italic()
                        .foregroundStyle(.white)
                        .shadow(color: .black.opacity(0.2), radius: 6, y: 3)
                    Text(subtitle)
                        .font(.headline)
                        .foregroundStyle(.white.opacity(0.92))
                        .multilineTextAlignment(.center)
                }
                .scaleEffect(appeared || reduceMotion ? 1 : 0.6)
                .opacity(appeared ? 1 : 0)

                HStack(spacing: -28) {
                    avatar(urlString: myProfile?.normalizedImageURLs.first, initials: myProfile?.profileInitials ?? "You")
                        .rotationEffect(.degrees(appeared && !reduceMotion ? -8 : 0))
                        .offset(x: appeared || reduceMotion ? 0 : -120)
                    avatar(urlString: match.profile.normalizedImageURLs.first, initials: match.profile.profileInitials)
                        .rotationEffect(.degrees(appeared && !reduceMotion ? 8 : 0))
                        .offset(x: appeared || reduceMotion ? 0 : 120)
                }
                .overlay {
                    Image(systemName: "heart.fill")
                        .font(.system(size: 34))
                        .foregroundStyle(.white)
                        .padding(12)
                        .background(Circle().fill(Color.pink))
                        .overlay(Circle().stroke(.white, lineWidth: 3))
                        .scaleEffect(appeared ? 1 : 0.2)
                        .offset(y: 70)
                }
                .opacity(appeared ? 1 : 0)
                .padding(.bottom, 40)

                Spacer(minLength: 0)

                VStack(spacing: 12) {
                    Button(action: onSendMessage) {
                        Label(
                            primaryTitle,
                            systemImage: match.chatId == nil ? "sparkles" : "bubble.left.and.bubble.right.fill"
                        )
                            .font(.headline)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 16)
                            .foregroundStyle(Color.pink)
                            .background(Capsule().fill(.white))
                    }
                    .buttonStyle(DatingPressableButtonStyle())

                    Button(action: onKeepSwiping) {
                        Text("Keep swiping")
                            .font(.headline)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 16)
                            .foregroundStyle(.white)
                            .overlay(Capsule().stroke(.white.opacity(0.85), lineWidth: 2))
                    }
                    .buttonStyle(DatingPressableButtonStyle())
                }
                .padding(.horizontal, 28)
                .padding(.bottom, 24)
                .opacity(appeared ? 1 : 0)
            }
        }
        .onAppear {
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            withAnimation(reduceMotion ? .easeOut(duration: 0.2) : .spring(response: 0.55, dampingFraction: 0.62)) {
                appeared = true
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isModal)
    }

    private var subtitle: String {
        let name = match.profile.displayName
        if match.chatId != nil {
            return "You and \(name) liked each other."
        }
        return hasActiveBlindPass
            ? "You and \(name) liked each other. Start chatting on Blind Date now."
            : "You and \(name) liked each other. Join Blind Date to start chatting."
    }

    private var primaryTitle: String {
        if match.chatId != nil { return "Send a message" }
        return hasActiveBlindPass ? "Start chatting" : "Join Blind Date to chat"
    }

    private func avatar(urlString: String?, initials: String) -> some View {
        Group {
            if let urlString, !urlString.isEmpty {
                DateHubCachedRemoteImage(urlString: urlString, contentMode: .fill, accessibilityLabel: initials)
            } else {
                ZStack {
                    LinearGradient(colors: [.pink, .purple], startPoint: .topLeading, endPoint: .bottomTrailing)
                    Text(initials)
                        .font(.system(size: 40, weight: .bold, design: .rounded))
                        .foregroundStyle(.white)
                }
            }
        }
        .frame(width: 150, height: 150)
        .clipShape(Circle())
        .overlay(Circle().stroke(.white, lineWidth: 5))
        .shadow(color: .black.opacity(0.25), radius: 12, y: 6)
    }

    private var floatingHearts: some View {
        GeometryReader { geo in
            ForEach(0..<10, id: \.self) { index in
                let x = CGFloat((index * 37) % 100) / 100 * geo.size.width
                let size = CGFloat(14 + (index * 7) % 22)
                Image(systemName: "heart.fill")
                    .font(.system(size: size))
                    .foregroundStyle(.white.opacity(0.14 + Double(index % 3) * 0.06))
                    .position(
                        x: x,
                        y: appeared && !reduceMotion
                            ? geo.size.height * CGFloat(index % 5) / 6
                            : geo.size.height + 40
                    )
                    .animation(
                        reduceMotion ? nil : .easeOut(duration: 1.6).delay(Double(index) * 0.08),
                        value: appeared
                    )
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

struct DatingMatchesStrip: View {
    let matches: [DatingProfileRecord]
    var likesYou: [DatingProfileRecord] = []
    var onOpenLikesYou: () -> Void = {}
    let onOpen: (DatingProfileRecord) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Text("Matches")
                    .font(.subheadline.weight(.bold))
                if !matches.isEmpty {
                    Text("\(matches.count)")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(Color.pink))
                }
            }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 12) {
                    if !likesYou.isEmpty {
                        likesYouTile
                    }
                    ForEach(matches) { profile in
                        Button {
                            onOpen(profile)
                        } label: {
                            VStack(spacing: 4) {
                                matchAvatar(profile)
                                Text(profile.displayName)
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(.primary)
                                    .lineLimit(1)
                                    .frame(width: 60)
                            }
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Chat with \(profile.displayName)")
                    }
                }
                .padding(.vertical, 2)
            }
        }
    }

    private var likesYouTile: some View {
        Button(action: onOpenLikesYou) {
            VStack(spacing: 4) {
                ZStack {
                    if let url = likesYou.first?.normalizedImageURLs.first {
                        DateHubCachedRemoteImage(urlString: url, contentMode: .fill)
                            .blur(radius: 6)
                    }
                    LinearGradient(
                        colors: [Color.yellow.opacity(0.75), Color.orange.opacity(0.85)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                    .opacity(0.8)
                    Text("\(likesYou.count)")
                        .font(.headline.weight(.heavy))
                        .foregroundStyle(.white)
                }
                .frame(width: 56, height: 56)
                .clipShape(Circle())
                .overlay(Circle().stroke(Color.yellow, lineWidth: 2.5))
                Text("Likes you")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.primary)
                    .frame(width: 60)
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(likesYou.count) people like you")
    }

    private func matchAvatar(_ profile: DatingProfileRecord) -> some View {
        Group {
            if let url = profile.normalizedImageURLs.first {
                DateHubCachedRemoteImage(urlString: url, contentMode: .fill, accessibilityLabel: profile.displayName)
            } else {
                ZStack {
                    LinearGradient(colors: [.pink, .purple], startPoint: .topLeading, endPoint: .bottomTrailing)
                    Text(profile.profileInitials)
                        .font(.headline.weight(.bold))
                        .foregroundStyle(.white)
                }
            }
        }
        .frame(width: 56, height: 56)
        .clipShape(Circle())
        .overlay(
            Circle().stroke(
                LinearGradient(colors: [.pink, .orange], startPoint: .topLeading, endPoint: .bottomTrailing),
                lineWidth: 2.5
            )
        )
    }
}

struct DatingSendMessageButton: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Label("Chat on Blind Date", systemImage: "sparkles")
                .fontWeight(.semibold)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 4)
        }
        .buttonStyle(.borderedProminent)
        .buttonBorderShape(.capsule)
        .tint(.pink)
    }
}

struct DatingLikesYouSheet: View {
    let user: AppSessionUser
    @Bindable var viewModel: DateHubViewModel
    @Environment(\.dismiss) private var dismiss
    @State private var gallery: DatePhotoGalleryContext?

    private let columns = Array(repeating: GridItem(.flexible(), spacing: 12), count: 2)

    var body: some View {
        NavigationStack {
            ScrollView {
                let likes = viewModel.datingLikesYou
                if likes.isEmpty {
                    VStack(spacing: 12) {
                        Image(systemName: "heart.circle")
                            .font(.system(size: 54))
                            .foregroundStyle(.pink)
                        Text("No new likes right now")
                            .font(.headline)
                        Text("When someone likes you, they'll show up here. Like them back to match instantly.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                    }
                    .padding(32)
                } else {
                    VStack(alignment: .leading, spacing: 12) {
                        Text(viewModel.hasActiveBlindPass
                             ? "Like someone back to accept, then start chatting on Blind Date right away."
                             : "Like someone back to accept, then join Blind Date to start chatting.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                        LazyVGrid(columns: columns, spacing: 12) {
                            ForEach(likes) { profile in
                                likeCard(profile)
                            }
                        }
                    }
                    .padding(16)
                }
            }
            .navigationTitle("Likes you")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .fullScreenCover(item: $gallery) { context in
                DatePhotoGalleryView(
                    urls: context.urls,
                    startIndex: context.startIndex,
                    title: context.title,
                    onClose: { gallery = nil }
                )
            }
        }
    }

    private func likeCard(_ profile: DatingProfileRecord) -> some View {
        VStack(spacing: 8) {
            NavigationLink {
                DatingMemberProfileView(
                    user: user,
                    profile: profile,
                    inviteState: viewModel.datingInviteState(for: profile.uid),
                    isSendingInvite: viewModel.isSendingDatingLike(to: profile.uid),
                    isBlocked: viewModel.isBlockedDatingProfile(profile.uid),
                    onSendChatInvitation: {
                        Task { await viewModel.sendDatingLike(to: profile.uid) }
                    },
                    onBlockUser: {
                        Task { await viewModel.blockDatingProfile(profile) }
                    },
                    onOpenGallery: { urls, index in
                        gallery = DatePhotoGalleryContext(urls: urls, startIndex: index, title: profile.displayName)
                    },
                    viewerInterests: Set(viewModel.myDatingProfile?.interests ?? []),
                    superLikedYou: viewModel.superLikedMe(profile.uid),
                    receivedComment: viewModel.datingComment(from: profile.uid),
                    onSendComment: { await viewModel.sendDatingComment(to: profile.uid, text: $0) }
                )
            } label: {
                Color.clear
                    .aspectRatio(3.0 / 4.0, contentMode: .fit)
                    .overlay {
                        if let url = profile.normalizedImageURLs.first {
                            DateHubCachedRemoteImage(urlString: url, contentMode: .fill, accessibilityLabel: profile.displayName)
                        } else {
                            LinearGradient(colors: [.pink, .purple], startPoint: .topLeading, endPoint: .bottomTrailing)
                                .overlay {
                                    Text(profile.profileInitials)
                                        .font(.title.weight(.bold))
                                        .foregroundStyle(.white)
                                }
                        }
                    }
                    .overlay(alignment: .bottomLeading) {
                        Text(profile.nameWithAge)
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(.white)
                            .lineLimit(1)
                            .padding(10)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(
                                LinearGradient(colors: [.clear, .black.opacity(0.7)], startPoint: .top, endPoint: .bottom)
                            )
                    }
                    .overlay(alignment: .topTrailing) {
                        if viewModel.superLikedMe(profile.uid) {
                            Image(systemName: "star.fill")
                                .font(.caption.weight(.bold))
                                .foregroundStyle(.white)
                                .padding(6)
                                .background(Circle().fill(Color.blue))
                                .padding(8)
                                .accessibilityLabel("Super Liked you")
                        }
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            }
            .buttonStyle(.plain)

            if let comment = viewModel.datingComment(from: profile.uid) {
                DatingReceivedCommentCard(comment: comment, compact: true)
            }

            HStack(spacing: 10) {
                Button {
                    withAnimation(.snappy) { viewModel.passDatingProfile(profile) }
                } label: {
                    Image(systemName: "xmark")
                        .font(.headline.weight(.bold))
                        .frame(maxWidth: .infinity, minHeight: 36)
                }
                .buttonStyle(.bordered)
                .tint(.red)
                .accessibilityLabel("Pass on \(profile.displayName)")

                Button {
                    Task { await viewModel.sendDatingLike(to: profile.uid) }
                } label: {
                    Image(systemName: "heart.fill")
                        .font(.headline.weight(.bold))
                        .frame(maxWidth: .infinity, minHeight: 36)
                }
                .buttonStyle(.borderedProminent)
                .tint(.pink)
                .disabled(viewModel.isSendingDatingLike(to: profile.uid))
                .accessibilityLabel("Like \(profile.displayName) back")
            }
        }
    }
}
