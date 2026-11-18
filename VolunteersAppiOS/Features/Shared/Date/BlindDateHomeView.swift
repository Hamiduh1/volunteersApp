import SwiftUI

enum BlindDateTheme {
    static let backgroundTop = Color(red: 0.07, green: 0.03, blue: 0.14)
    static let backgroundMid = Color(red: 0.19, green: 0.05, blue: 0.28)
    static let backgroundBottom = Color(red: 0.05, green: 0.02, blue: 0.09)
    static let rose = Color(red: 1.0, green: 0.36, blue: 0.55)
    static let amber = Color(red: 1.0, green: 0.64, blue: 0.32)
    static let gold = Color(red: 1.0, green: 0.82, blue: 0.42)
    static let card = Color.white.opacity(0.07)
    static let cardStroke = Color.white.opacity(0.12)

    static var accent: LinearGradient {
        LinearGradient(colors: [rose, amber], startPoint: .leading, endPoint: .trailing)
    }

    static var background: some View {
        LinearGradient(
            colors: [backgroundTop, backgroundMid, backgroundBottom],
            startPoint: .top,
            endPoint: .bottom
        )
        .ignoresSafeArea()
    }
}

struct BlindDatePaywallContext: Identifiable {
    let id = UUID()
    let partner: DatingProfileRecord?
}

struct BlindDateHomeView: View {
    let user: AppSessionUser
    @Bindable var viewModel: DateHubViewModel
    var focusPartnerId: String?
    let onOpenChat: (String) -> Void
    let onOpenBlindMember: (BlindDateProfileRecord) -> Void
    let onOpenDatingProfile: (DatingProfileRecord) -> Void

    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var scenePhase
    @State private var paywall: BlindDatePaywallContext?

    private let poolColumns = Array(repeating: GridItem(.flexible(), spacing: 12), count: 2)

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                heroCard

                if let hold = viewModel.blindMatchHoldStatusMessage, viewModel.hasActiveBlindPass {
                    noticeBanner(hold, systemImage: "hourglass")
                }

                matchesSection

                if !viewModel.visibleDatingComments.isEmpty {
                    commentsSection
                }

                if viewModel.hasActiveBlindPass {
                    if !poolInvitations.isEmpty {
                        invitationsSection
                    }
                    discoverSection
                } else {
                    howItWorksSection
                }

                finePrint
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)
            .padding(.bottom, 36)
        }
        .scrollIndicators(.hidden)
        .background(BlindDateTheme.background)
        .toolbarBackground(BlindDateTheme.backgroundTop, for: .navigationBar)
        .toolbarBackground(.visible, for: .navigationBar)
        .toolbarColorScheme(.dark, for: .navigationBar)
        .overlay(alignment: .bottom) {
            if let toast = viewModel.datingLoopToastMessage {
                DateHubSharedViews.datingLoopToast(toast)
                    .padding(.bottom, 12)
            }
        }
        .animation(.easeInOut(duration: 0.2), value: viewModel.datingLoopToastMessage)
        .refreshable {
            await viewModel.reloadBlindDateState()
            await viewModel.refreshBlindDatePaymentPreview()
        }
        .task {
            await viewModel.refreshPartnerBlindStatuses()
            if !viewModel.hasBlindPaymentPreview {
                await viewModel.refreshBlindDatePaymentPreview()
            }
        }
        .onChange(of: viewModel.blindCheckoutURL) { _, url in
            guard let url else { return }
            viewModel.blindCheckoutURL = nil
            paywall = nil
            openURL(url)
        }
        .onChange(of: scenePhase) { _, phase in
            guard phase == .active else { return }
            Task { await viewModel.reloadBlindDateState() }
        }
        .sheet(item: $paywall) { context in
            BlindDatePaywallSheet(viewModel: viewModel, partner: context.partner)
                .presentationDetents([.large])
                .presentationDragIndicator(.visible)
                .environment(\.colorScheme, .dark)
                .dateHubErrorAlert(viewModel)
        }
        .environment(\.colorScheme, .dark)
    }

    // MARK: - Hero

    private var heroCard: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Label("BLIND DATE", systemImage: "sparkles")
                    .font(.caption.weight(.heavy))
                    .tracking(1.6)
                    .foregroundStyle(BlindDateTheme.gold)
                Spacer()
                statusPill
            }

            VStack(alignment: .leading, spacing: 8) {
                Text(heroTitle)
                    .font(.system(.title, design: .rounded, weight: .heavy))
                    .foregroundStyle(.white)
                    .fixedSize(horizontal: false, vertical: true)
                Text(heroSubtitle)
                    .font(.subheadline)
                    .foregroundStyle(.white.opacity(0.78))
                    .fixedSize(horizontal: false, vertical: true)
            }

            if viewModel.hasActiveBlindPass {
                HStack(spacing: 10) {
                    statTile(value: "\(readyPairCount)", label: "Ready to chat")
                    statTile(value: "\(poolInvitations.count)", label: "Invites")
                    statTile(value: "\(viewModel.filteredBlindProfiles.count)", label: "In the pool")
                }
            } else {
                priceRow
            }

            heroActions
        }
        .padding(20)
        .background(
            ZStack {
                LinearGradient(
                    colors: [
                        Color(red: 0.36, green: 0.10, blue: 0.45),
                        Color(red: 0.62, green: 0.14, blue: 0.42),
                        Color(red: 0.86, green: 0.30, blue: 0.38)
                    ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
                Image(systemName: "heart.fill")
                    .font(.system(size: 180))
                    .foregroundStyle(.white.opacity(0.06))
                    .rotationEffect(.degrees(-14))
                    .offset(x: 120, y: -40)
                    .accessibilityHidden(true)
            }
        )
        .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 28, style: .continuous)
                .stroke(.white.opacity(0.18), lineWidth: 1)
        )
        .shadow(color: BlindDateTheme.rose.opacity(0.35), radius: 24, y: 12)
    }

    private var statusPillStyle: (title: String, color: Color) {
        switch viewModel.blindStatus {
        case .active: return ("Pass active", .green)
        case .matched: return ("Matched", BlindDateTheme.gold)
        case .awaitingPayment: return ("Payment pending", .orange)
        case .notJoined, .expired: return ("No pass", Color.white.opacity(0.7))
        }
    }

    private var statusPill: some View {
        let (title, color) = statusPillStyle
        return HStack(spacing: 6) {
            Circle().fill(color).frame(width: 7, height: 7)
            Text(title)
                .font(.caption2.weight(.bold))
                .foregroundStyle(.white)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(Capsule().fill(.black.opacity(0.25)))
    }

    private var heroTitle: String {
        switch viewModel.blindStatus {
        case .active:
            return "You're in. Pick someone worth it."
        case .matched:
            if let name = viewModel.blindMatchedPartnerName, !name.isEmpty {
                return "You're matched with \(name)"
            }
            return "You're matched"
        case .awaitingPayment:
            return "Finishing your payment"
        case .notJoined, .expired:
            return "Meet someone who's serious"
        }
    }

    private var heroSubtitle: String {
        switch viewModel.blindStatus {
        case .active:
            return "Your pass covers your next match. Start a chat with a Dating Loop match or invite someone from the pool."
        case .matched:
            return "Your pass is used on this chat. Get a new pass whenever you're ready to meet someone else."
        case .awaitingPayment:
            if viewModel.isBlindMobileMoneyPaymentPending {
                return viewModel.blindPaymentDetail ?? "Approve the prompt on your phone. Your pass activates as soon as the payment clears."
            }
            return viewModel.blindPaymentDetail ?? "Finish secure checkout to activate your pass."
        case .notJoined, .expired:
            return "Private one-on-one chats with members who paid to be here. Reply to comments, unlock your matches, and skip the small talk."
        }
    }

    private var priceRow: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(viewModel.blindDatePriceLabel)
                .font(.system(size: 40, weight: .heavy, design: .rounded))
                .foregroundStyle(.white)
                .contentTransition(.numericText())
            VStack(alignment: .leading, spacing: 2) {
                Text(viewModel.isStaffExempt ? "staff pass" : "per chat")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white.opacity(0.9))
                if let estimate = viewModel.blindMobileMoneyLocalEstimate {
                    Text("\(estimate) with mobile money")
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.7))
                }
            }
        }
    }

    @ViewBuilder
    private var heroActions: some View {
        if let loadError = viewModel.blindOverviewLoadError, !viewModel.hasLoadedBlindOverview {
            VStack(alignment: .leading, spacing: 10) {
                Label(loadError, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.white.opacity(0.85))
                secondaryButton("Try again", systemImage: "arrow.clockwise") {
                    Task { await viewModel.retryBlindOverview() }
                }
            }
        } else if !viewModel.hasLoadedBlindOverview {
            HStack(spacing: 10) {
                ProgressView().tint(.white)
                Text("Checking your pass…")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white.opacity(0.85))
            }
            .frame(maxWidth: .infinity, minHeight: 50)
        } else {
            loadedHeroActions
        }
    }

    @ViewBuilder
    private var loadedHeroActions: some View {
        switch viewModel.blindStatus {
        case .notJoined, .expired:
            primaryButton(viewModel.blindDatePricedTitle("Get your pass"), systemImage: "ticket.fill") {
                paywall = BlindDatePaywallContext(partner: nil)
            }
        case .awaitingPayment:
            VStack(spacing: 10) {
                if !viewModel.isBlindMobileMoneyPaymentPending {
                    // Resuming reuses the pending checkout session instead of charging twice.
                    primaryButton("Continue to secure checkout", systemImage: "lock.fill", isBusy: viewModel.isProcessingBlindPayment) {
                        Task { await viewModel.payForBlindDate(using: .stripeCard) }
                    }
                }
                secondaryButton("Check payment status", systemImage: "arrow.clockwise") {
                    Task { await viewModel.reloadBlindDateState() }
                }
            }
        case .matched:
            VStack(spacing: 10) {
                if let chatId = viewModel.matchedChatId {
                    primaryButton("Open private chat", systemImage: "bubble.left.and.bubble.right.fill") {
                        onOpenChat(chatId)
                    }
                }
                secondaryButton(viewModel.blindDatePricedTitle("Meet someone new"), systemImage: "arrow.triangle.2.circlepath") {
                    paywall = BlindDatePaywallContext(partner: nil)
                }
            }
        case .active:
            VStack(alignment: .leading, spacing: 10) {
                Text("Your pass is active only while your Dating Loop profile stays eligible.")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.white.opacity(0.8))
                secondaryButton("Leave Blind Date", systemImage: "eye.slash") {
                    Task { await viewModel.leaveBlindDate() }
                }
            }
        }
    }

    private var readyPairCount: Int {
        viewModel.blindDatePairings.filter {
            $0.stage == .readyToStart || $0.stage == .partnerInvitedYou
        }.count
    }

    // MARK: - Matches

    private var matchesSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            sectionTitle("Your matches", subtitle: "People you matched with on Dating Loop", count: viewModel.blindDatePairings.count)

            if viewModel.blindDatePairings.isEmpty && !viewModel.hasLoadedDatingProfiles {
                HStack(spacing: 10) {
                    ProgressView().tint(.white)
                    Text("Loading your matches…")
                        .font(.subheadline)
                        .foregroundStyle(.white.opacity(0.7))
                }
                .frame(maxWidth: .infinity, minHeight: 88)
                .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(BlindDateTheme.card))
            } else if viewModel.blindDatePairings.isEmpty {
                emptyCard(
                    systemImage: "heart.text.square",
                    title: "No matches yet",
                    message: "When you and someone like each other on Dating Loop, they show up here so you can chat."
                )
            } else {
                VStack(spacing: 10) {
                    ForEach(viewModel.blindDatePairings) { pairing in
                        pairingRow(pairing)
                    }
                }
            }
        }
    }

    private func pairingRow(_ pairing: BlindDatePairing) -> some View {
        let profile = pairing.profile
        let isFocused = profile.uid == focusPartnerId
        return HStack(spacing: 12) {
            Button {
                onOpenDatingProfile(profile)
            } label: {
                avatar(urlString: profile.normalizedImageURLs.first, initials: profile.profileInitials, size: 58)
                    .overlay(alignment: .bottomTrailing) {
                        stageBadge(pairing.stage)
                    }
            }
            .buttonStyle(.plain)
            .accessibilityLabel("View \(profile.displayName)'s profile")

            VStack(alignment: .leading, spacing: 4) {
                Text(profile.nameWithAge)
                    .font(.headline)
                    .foregroundStyle(.white)
                    .lineLimit(1)
                Text(stageMessage(pairing.stage, name: profile.displayName))
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.7))
                    .lineLimit(2)
            }
            Spacer(minLength: 4)
            pairingAction(pairing)
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .fill(BlindDateTheme.card)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .stroke(isFocused ? BlindDateTheme.gold : BlindDateTheme.cardStroke, lineWidth: isFocused ? 2 : 1)
        )
    }

    private func stageMessage(_ stage: BlindDatePairStage, name: String) -> String {
        switch stage {
        case .chatReady:
            return "Your chat is open"
        case .partnerInvitedYou:
            return "\(name) is waiting to chat with you"
        case .readyToStart:
            return "You both have a pass. Start chatting now"
        case .invitedPartner:
            return "Chat request sent. Waiting for \(name)"
        case .waitingForPartnerPass:
            return "We'll let you know when \(name) joins Blind Date"
        case .myPaymentProcessing:
            return "Your payment is processing"
        case .needsMyPass:
            return viewModel.blindStatus == .matched
                ? "Get a new pass to start chatting with \(name)"
                : "Join Blind Date to start chatting with \(name)"
        }
    }

    private func stageBadgeStyle(_ stage: BlindDatePairStage) -> (icon: String, color: Color)? {
        switch stage {
        case .chatReady: return ("bubble.fill", .green)
        case .partnerInvitedYou, .readyToStart: return ("bolt.heart.fill", BlindDateTheme.rose)
        case .needsMyPass: return ("lock.fill", BlindDateTheme.amber)
        case .invitedPartner, .waitingForPartnerPass, .myPaymentProcessing: return nil
        }
    }

    @ViewBuilder
    private func stageBadge(_ stage: BlindDatePairStage) -> some View {
        if let style = stageBadgeStyle(stage) {
            Image(systemName: style.icon)
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: 22, height: 22)
                .background(Circle().fill(style.color))
                .overlay(Circle().stroke(BlindDateTheme.backgroundTop, lineWidth: 2))
                .offset(x: 3, y: 3)
                .accessibilityHidden(true)
        }
    }

    @ViewBuilder
    private func pairingAction(_ pairing: BlindDatePairing) -> some View {
        let uid = pairing.profile.uid
        let isBusy = viewModel.startingBlindChatIds.contains(uid) || viewModel.isSendingBlindInvitation(to: uid)
        switch pairing.stage {
        case .chatReady(let chatId):
            pillButton("Open chat", filled: true) { onOpenChat(chatId) }
        case .partnerInvitedYou:
            pillButton("Accept", filled: true, isBusy: isBusy) {
                Task {
                    if let chatId = await viewModel.startBlindDateChat(with: uid) {
                        onOpenChat(chatId)
                    }
                }
            }
        case .readyToStart:
            pillButton("Start chat", filled: true, isBusy: isBusy) {
                Task {
                    if let chatId = await viewModel.startBlindDateChat(with: uid) {
                        onOpenChat(chatId)
                    }
                }
            }
        case .needsMyPass:
            pillButton(viewModel.blindDatePricedTitle("Unlock chat"), filled: true) {
                paywall = BlindDatePaywallContext(partner: pairing.profile)
            }
        case .invitedPartner, .waitingForPartnerPass:
            Image(systemName: "hourglass")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.white.opacity(0.6))
                .accessibilityLabel("Waiting")
        case .myPaymentProcessing:
            ProgressView()
                .tint(.white)
        }
    }

    // MARK: - Comments

    private var commentsSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            sectionTitle(
                "Comments for you",
                subtitle: "Only you can see these. Reply here on Blind Date.",
                count: viewModel.visibleDatingComments.count
            )
            VStack(spacing: 10) {
                ForEach(viewModel.visibleDatingComments) { comment in
                    commentCard(comment)
                }
            }
        }
    }

    private func commentCard(_ comment: DatingCommentRecord) -> some View {
        let profile = viewModel.datingProfiles.first { $0.uid == comment.senderId }
        let name = profile?.displayName ?? (comment.senderName.isEmpty ? "Someone" : comment.senderName)
        let isMatched = viewModel.datingInviteState(for: comment.senderId).isAccepted
        let photo = profile?.normalizedImageURLs.first ?? (comment.senderPhotoUrl.isEmpty ? nil : comment.senderPhotoUrl)

        return VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 12) {
                Button {
                    if let profile { onOpenDatingProfile(profile) }
                } label: {
                    avatar(urlString: photo, initials: String(name.prefix(1)).uppercased(), size: 44)
                }
                .buttonStyle(.plain)
                .disabled(profile == nil)

                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text(name)
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(.white)
                        if let date = comment.createdAt {
                            Text(date, format: .relative(presentation: .named))
                                .font(.caption2)
                                .foregroundStyle(.white.opacity(0.55))
                        }
                        Spacer(minLength: 0)
                        Button {
                            Task { await viewModel.dismissDatingComment(comment) }
                        } label: {
                            Image(systemName: "xmark")
                                .font(.caption.weight(.bold))
                                .foregroundStyle(.white.opacity(0.55))
                                .frame(width: 44, height: 44)
                                .contentShape(Rectangle())
                        }
                        .padding(-8)
                        .accessibilityLabel("Dismiss comment from \(name)")
                    }
                    Text("“\(comment.text)”")
                        .font(.subheadline)
                        .foregroundStyle(.white.opacity(0.92))
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            if isMatched {
                let stage = viewModel.blindPairStage(for: comment.senderId)
                HStack {
                    Label("You matched", systemImage: "heart.fill")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(BlindDateTheme.rose)
                    Spacer()
                    if let profile {
                        pairingAction(BlindDatePairing(profile: profile, stage: stage))
                    }
                }
            } else {
                pillButton(
                    "Like back & reply",
                    filled: true,
                    isBusy: viewModel.isSendingDatingLike(to: comment.senderId)
                ) {
                    Task { await viewModel.replyToDatingComment(comment) }
                }
                .frame(maxWidth: .infinity, alignment: .trailing)
            }
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .fill(BlindDateTheme.card)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .stroke(BlindDateTheme.cardStroke, lineWidth: 1)
        )
    }

    // MARK: - Pool invitations

    private var poolInvitations: [BlindDateInvitationRecord] {
        let matchIds = Set(viewModel.blindDatePairings.map(\.id))
        return viewModel.receivedInvitations.filter {
            !matchIds.contains($0.senderId) && !viewModel.isBlockedDatingProfile($0.senderId)
        }
    }

    private var invitationsSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            sectionTitle("Invites for you", subtitle: "Accepting opens a private chat and uses your pass", count: poolInvitations.count)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 12) {
                    ForEach(poolInvitations) { invite in
                        invitationCard(invite)
                    }
                }
            }
        }
    }

    private func invitationCard(_ invite: BlindDateInvitationRecord) -> some View {
        let name = invite.senderName.isEmpty ? "Someone" : invite.senderName
        let pool = viewModel.blindProfiles.first { $0.userId == invite.senderId }
        let photo = pool?.normalizedMediaURLs.first ?? (invite.senderProfilePictureUrl.isEmpty ? nil : invite.senderProfilePictureUrl)
        let isBusy = viewModel.startingBlindChatIds.contains(invite.senderId)

        return VStack(spacing: 10) {
            Button {
                if let pool { onOpenBlindMember(pool) }
            } label: {
                photoTile(urlString: photo, initials: String(name.prefix(1)).uppercased(), title: name)
                    .frame(width: 150, height: 190)
            }
            .buttonStyle(.plain)
            .disabled(pool == nil)

            HStack(spacing: 8) {
                Button {
                    Task { await viewModel.declineBlindInvitation(invite) }
                } label: {
                    Image(systemName: "xmark")
                        .font(.subheadline.weight(.bold))
                        .frame(width: 44, height: 44)
                        .foregroundStyle(.white)
                        .background(Capsule().fill(.white.opacity(0.12)))
                }
                .accessibilityLabel("Decline \(name)")
                pillButton("Accept", filled: true, isBusy: isBusy) {
                    Task {
                        if let chatId = await viewModel.startBlindDateChat(with: invite.senderId) {
                            onOpenChat(chatId)
                        }
                    }
                }
            }
        }
        .frame(width: 150)
    }

    // MARK: - Discover pool

    private var discoverSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            sectionTitle("Discover", subtitle: "Members with an active pass", count: viewModel.filteredBlindProfiles.count)

            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.white.opacity(0.6))
                TextField(
                    "",
                    text: Binding(
                        get: { viewModel.blindSearchQuery },
                        set: { viewModel.updateBlindSearchQuery($0) }
                    ),
                    prompt: Text("Search by name").foregroundStyle(.white.opacity(0.45))
                )
                .foregroundStyle(.white)
                .autocorrectionDisabled()
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 11)
            .background(Capsule().fill(.white.opacity(0.08)))

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(BlindGenderFilter.allCases) { filter in
                        let selected = viewModel.blindGenderFilter == filter
                        Button(filter.rawValue) {
                            withAnimation(.snappy) { viewModel.updateBlindGenderFilter(filter) }
                        }
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 14)
                        .padding(.vertical, 7)
                        .foregroundStyle(selected ? .black : .white)
                        .background(Capsule().fill(selected ? AnyShapeStyle(BlindDateTheme.accent) : AnyShapeStyle(Color.white.opacity(0.1))))
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(selected ? .isSelected : [])
                        .sensoryFeedback(.selection, trigger: selected)
                    }
                }
            }

            if viewModel.filteredBlindProfiles.isEmpty {
                emptyCard(
                    systemImage: "person.2.slash",
                    title: "No one here yet",
                    message: "New members join every day. Pull down to refresh."
                )
            } else {
                LazyVGrid(columns: poolColumns, spacing: 12) {
                    ForEach(viewModel.filteredBlindProfiles) { profile in
                        Button {
                            onOpenBlindMember(profile)
                        } label: {
                            photoTile(
                                urlString: profile.normalizedMediaURLs.first,
                                initials: profile.profileInitials,
                                title: profile.displayName,
                                badge: viewModel.blindInviteState(for: profile.userId) == .pending ? "Invited" : nil
                            )
                            .aspectRatio(3.0 / 4.0, contentMode: .fit)
                        }
                        .buttonStyle(DatingPressableButtonStyle())
                    }
                }
            }
        }
    }

    // MARK: - How it works

    private var howItWorksSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            sectionTitle("How it works", subtitle: nil, count: nil)
            VStack(spacing: 0) {
                howStep(1, icon: "heart.circle.fill", title: "Match for free on Dating Loop", detail: "Browse, like, and comment. When you both like each other, it's a match.")
                howStep(2, icon: "ticket.fill", title: "Get a Blind Date pass", detail: "Pay once to chat with your next match. They get their own pass, so everyone here is serious.")
                howStep(3, icon: "bubble.left.and.bubble.right.fill", title: "Chat privately", detail: "Your one-on-one chat opens as soon as you both have a pass. Ready for someone new? Get another pass.", isLast: true)
            }
            .padding(16)
            .background(
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .fill(BlindDateTheme.card)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .stroke(BlindDateTheme.cardStroke, lineWidth: 1)
            )
        }
    }

    private func howStep(_ number: Int, icon: String, title: String, detail: String, isLast: Bool = false) -> some View {
        HStack(alignment: .top, spacing: 14) {
            VStack(spacing: 0) {
                Image(systemName: icon)
                    .font(.system(size: 16, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 38, height: 38)
                    .background(Circle().fill(BlindDateTheme.accent))
                if !isLast {
                    Rectangle()
                        .fill(.white.opacity(0.15))
                        .frame(width: 2)
                        .frame(maxHeight: .infinity)
                }
            }
            VStack(alignment: .leading, spacing: 4) {
                Text("\(number). \(title)")
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(.white)
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.7))
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.bottom, isLast ? 0 : 18)
        }
    }

    private var finePrint: some View {
        Text("Liking is free. To chat, you each need a Blind Date pass (1 pass = 1 chat). The pass is used when your chat opens. Payments are processed securely.")
            .font(.caption2)
            .foregroundStyle(.white.opacity(0.5))
            .frame(maxWidth: .infinity, alignment: .center)
            .multilineTextAlignment(.center)
            .padding(.top, 4)
    }

    // MARK: - Building blocks

    private func sectionTitle(_ title: String, subtitle: String?, count: Int?) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 8) {
                Text(title)
                    .font(.title3.weight(.bold))
                    .foregroundStyle(.white)
                if let count, count > 0 {
                    Text("\(count)")
                        .font(.caption.weight(.heavy))
                        .foregroundStyle(.black)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(BlindDateTheme.gold))
                }
            }
            if let subtitle {
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.6))
            }
        }
    }

    private func statTile(value: String, label: String) -> some View {
        VStack(spacing: 2) {
            Text(value)
                .font(.title2.weight(.heavy))
                .foregroundStyle(.white)
                .contentTransition(.numericText())
            Text(label)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.white.opacity(0.75))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 10)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(.black.opacity(0.2)))
    }

    private func noticeBanner(_ message: String, systemImage: String) -> some View {
        Label(message, systemImage: systemImage)
            .font(.caption.weight(.semibold))
            .foregroundStyle(.white.opacity(0.85))
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.orange.opacity(0.22)))
    }

    private func emptyCard(systemImage: String, title: String, message: String) -> some View {
        VStack(spacing: 8) {
            Image(systemName: systemImage)
                .font(.system(size: 30))
                .foregroundStyle(BlindDateTheme.accent)
            Text(title)
                .font(.subheadline.weight(.bold))
                .foregroundStyle(.white)
            Text(message)
                .font(.caption)
                .foregroundStyle(.white.opacity(0.65))
                .multilineTextAlignment(.center)
        }
        .padding(20)
        .frame(maxWidth: .infinity)
        .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(BlindDateTheme.card))
        .overlay(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .stroke(BlindDateTheme.cardStroke, style: StrokeStyle(lineWidth: 1, dash: [5, 4]))
        )
    }

    private func primaryButton(
        _ title: String,
        systemImage: String,
        isBusy: Bool = false,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 8) {
                if isBusy {
                    ProgressView().tint(.black)
                } else {
                    Image(systemName: systemImage)
                }
                Text(title)
            }
            .font(.headline)
            .foregroundStyle(.black)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 15)
            .background(Capsule().fill(BlindDateTheme.accent))
            .shadow(color: BlindDateTheme.rose.opacity(0.45), radius: 12, y: 6)
        }
        .buttonStyle(DatingPressableButtonStyle())
        .disabled(isBusy)
    }

    private func secondaryButton(_ title: String, systemImage: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: systemImage)
                .font(.headline)
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 14)
                .overlay(Capsule().stroke(.white.opacity(0.6), lineWidth: 1.5))
        }
        .buttonStyle(DatingPressableButtonStyle())
    }

    private func pillButton(
        _ title: String,
        filled: Bool,
        isBusy: Bool = false,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Group {
                if isBusy {
                    ProgressView().tint(filled ? .black : .white)
                } else {
                    Text(title)
                        .lineLimit(1)
                }
            }
            .font(.subheadline.weight(.bold))
            .foregroundStyle(filled ? .black : .white)
            .padding(.horizontal, 14)
            .frame(minHeight: 44)
            .background(
                Capsule().fill(filled ? AnyShapeStyle(BlindDateTheme.accent) : AnyShapeStyle(Color.white.opacity(0.12)))
            )
        }
        .buttonStyle(DatingPressableButtonStyle())
        .disabled(isBusy)
    }

    private func avatar(urlString: String?, initials: String, size: CGFloat) -> some View {
        Group {
            if let urlString, !urlString.isEmpty {
                DateHubCachedRemoteImage(urlString: urlString, contentMode: .fill)
            } else {
                ZStack {
                    LinearGradient(colors: [BlindDateTheme.rose, .purple], startPoint: .topLeading, endPoint: .bottomTrailing)
                    Text(initials)
                        .font(.system(size: size * 0.36, weight: .bold, design: .rounded))
                        .foregroundStyle(.white)
                }
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
        .overlay(Circle().stroke(BlindDateTheme.accent, lineWidth: 2))
    }

    private func photoTile(urlString: String?, initials: String, title: String, badge: String? = nil) -> some View {
        Color.clear
            .overlay {
                if let urlString, !urlString.isEmpty {
                    DateHubCachedRemoteImage(urlString: urlString, contentMode: .fill, accessibilityLabel: title)
                } else {
                    LinearGradient(colors: [BlindDateTheme.rose, .purple], startPoint: .topLeading, endPoint: .bottomTrailing)
                        .overlay {
                            Text(initials)
                                .font(.title.weight(.bold))
                                .foregroundStyle(.white)
                        }
                }
            }
            .overlay(alignment: .bottomLeading) {
                Text(title)
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(
                        LinearGradient(colors: [.clear, .black.opacity(0.75)], startPoint: .top, endPoint: .bottom)
                    )
            }
            .overlay(alignment: .topTrailing) {
                if let badge {
                    Text(badge)
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(.black)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(Capsule().fill(BlindDateTheme.gold))
                        .padding(8)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .stroke(BlindDateTheme.cardStroke, lineWidth: 1)
            )
    }
}

struct BlindDatePaywallSheet: View {
    @Bindable var viewModel: DateHubViewModel
    let partner: DatingProfileRecord?

    @Environment(\.dismiss) private var dismiss
    @State private var rail: BlindDateFundingPreference = .stripeCard

    private var isFree: Bool { !viewModel.blindDateRequiresPayment }

    var body: some View {
        ScrollView {
            VStack(spacing: 22) {
                header

                VStack(alignment: .leading, spacing: 12) {
                    perk("lock.shield.fill", "Private one-on-one chat, only for the two of you")
                    perk("checkmark.seal.fill", "Everyone here paid to be here. Serious people only")
                    perk("text.bubble.fill", "Reply to the comments people left on your profile")
                    perk("ticket.fill", "Liking is free. To chat, you each need a pass: 1 pass = 1 chat")
                }
                .padding(18)
                .background(RoundedRectangle(cornerRadius: 22, style: .continuous).fill(BlindDateTheme.card))

                if !isFree {
                    paymentOptions
                }

                payButton

                Text(footnote)
                    .font(.caption2)
                    .foregroundStyle(.white.opacity(0.55))
                    .multilineTextAlignment(.center)
            }
            .padding(20)
        }
        .scrollIndicators(.hidden)
        .background(BlindDateTheme.background)
        .overlay(alignment: .topTrailing) {
            Button {
                dismiss()
            } label: {
                Image(systemName: "xmark")
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(.white)
                    .frame(width: 34, height: 34)
                    .background(Circle().fill(.white.opacity(0.15)))
                    .frame(width: 44, height: 44)
                    .contentShape(Circle())
            }
            .padding(11)
            .accessibilityLabel("Close")
        }
        .task {
            await viewModel.refreshBlindDatePaymentPreview()
        }
    }

    private var header: some View {
        VStack(spacing: 14) {
            if let partner {
                HStack(spacing: -18) {
                    avatar(viewModel.myDatingProfile?.normalizedImageURLs.first, initials: viewModel.myDatingProfile?.profileInitials ?? "You")
                    avatar(partner.normalizedImageURLs.first, initials: partner.profileInitials)
                }
                .overlay {
                    Image(systemName: "heart.fill")
                        .font(.system(size: 16, weight: .bold))
                        .foregroundStyle(.white)
                        .padding(8)
                        .background(Circle().fill(BlindDateTheme.rose))
                        .offset(y: 42)
                }
                .padding(.bottom, 10)
            } else {
                Image(systemName: "sparkles")
                    .font(.system(size: 34, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 84, height: 84)
                    .background(Circle().fill(BlindDateTheme.accent))
                    .shadow(color: BlindDateTheme.rose.opacity(0.5), radius: 18, y: 8)
            }

            Text(title)
                .font(.system(.title2, design: .rounded, weight: .heavy))
                .foregroundStyle(.white)
                .multilineTextAlignment(.center)

            if let partner, viewModel.partnerBlindStatuses[partner.uid] == .active {
                Label("\(partner.displayName) already has a pass, so you can chat right away", systemImage: "bolt.heart.fill")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(BlindDateTheme.gold)
                    .multilineTextAlignment(.center)
            }

            if viewModel.isBlindDatePriceKnown {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(viewModel.blindDatePriceLabel)
                        .font(.system(size: 52, weight: .heavy, design: .rounded))
                        .foregroundStyle(BlindDateTheme.accent)
                    if !isFree {
                        Text("/ chat")
                            .font(.headline)
                            .foregroundStyle(.white.opacity(0.7))
                    }
                }
            } else {
                Button {
                    Task { await viewModel.refreshBlindDatePaymentPreview() }
                } label: {
                    Label("Couldn't load the price · Retry", systemImage: "arrow.clockwise")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 16)
                        .frame(minHeight: 44)
                        .background(Capsule().fill(.white.opacity(0.12)))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.top, 28)
    }

    private var title: String {
        if let partner { return "Unlock your chat with \(partner.displayName)" }
        return viewModel.blindStatus == .matched ? "Ready to meet someone new?" : "Get your Blind Date pass"
    }

    private var paymentOptions: some View {
        VStack(spacing: 10) {
            railOption(
                .stripeCard,
                icon: "creditcard.fill",
                title: "Card",
                detail: viewModel.blindDateCardFundingSourceLabel,
                isAvailable: true
            )
            railOption(
                .afriexMobileMoney,
                icon: "iphone.radiowaves.left.and.right",
                title: "Mobile money",
                detail: [viewModel.blindDateMobileMoneyFundingSourceLabel, viewModel.blindMobileMoneyLocalEstimate]
                    .compactMap { $0 }
                    .joined(separator: " · "),
                isAvailable: viewModel.hasBlindMobileMoneyFundingSource
            )
        }
    }

    private func railOption(
        _ option: BlindDateFundingPreference,
        icon: String,
        title: String,
        detail: String,
        isAvailable: Bool
    ) -> some View {
        let selected = rail == option && isAvailable
        return Button {
            rail = option
        } label: {
            HStack(spacing: 14) {
                Image(systemName: icon)
                    .font(.title3)
                    .foregroundStyle(selected ? .black : .white)
                    .frame(width: 44, height: 44)
                    .background(Circle().fill(selected ? AnyShapeStyle(BlindDateTheme.accent) : AnyShapeStyle(Color.white.opacity(0.1))))
                VStack(alignment: .leading, spacing: 3) {
                    Text(title)
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(.white)
                    Text(detail)
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.65))
                        .multilineTextAlignment(.leading)
                }
                Spacer()
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundStyle(selected ? BlindDateTheme.gold : .white.opacity(0.35))
            }
            .padding(14)
            .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(BlindDateTheme.card))
            .overlay(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .stroke(selected ? BlindDateTheme.gold : BlindDateTheme.cardStroke, lineWidth: selected ? 2 : 1)
            )
            .opacity(isAvailable ? 1 : 0.5)
        }
        .buttonStyle(.plain)
        .disabled(!isAvailable)
    }

    private var payButton: some View {
        Button {
            Task {
                await viewModel.payForBlindDate(using: rail)
                if viewModel.errorMessage == nil {
                    dismiss()
                }
            }
        } label: {
            HStack(spacing: 8) {
                if viewModel.isProcessingBlindPayment {
                    ProgressView().tint(.black)
                } else {
                    Image(systemName: isFree ? "sparkles" : "lock.fill")
                }
                Text(payTitle)
            }
            .font(.headline)
            .foregroundStyle(.black)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 17)
            .background(Capsule().fill(BlindDateTheme.accent))
            .shadow(color: BlindDateTheme.rose.opacity(0.5), radius: 14, y: 6)
        }
        .buttonStyle(DatingPressableButtonStyle())
        .disabled(viewModel.isProcessingBlindPayment || (!isFree && !viewModel.hasBlindPaymentPreview))
    }

    private var payTitle: String {
        if isFree { return viewModel.isStaffExempt ? "Activate staff pass" : "Join free" }
        switch rail {
        case .stripeCard:
            return "Pay \(viewModel.blindDatePriceLabel) securely"
        case .afriexMobileMoney:
            return "Pay \(viewModel.blindDatePriceLabel) with mobile money"
        }
    }

    private var footnote: String {
        if isFree {
            return "Your pass covers your next match."
        }
        switch rail {
        case .stripeCard:
            return "You'll finish on Stripe's secure checkout page. Your pass activates as soon as payment is approved. Your match needs their own pass to chat."
        case .afriexMobileMoney:
            return "You'll get a prompt on your phone. Your pass activates once you approve it. Your match needs their own pass to chat."
        }
    }

    private func perk(_ icon: String, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: icon)
                .font(.subheadline.weight(.bold))
                .foregroundStyle(BlindDateTheme.gold)
                .frame(width: 22)
            Text(text)
                .font(.subheadline)
                .foregroundStyle(.white.opacity(0.9))
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func avatar(_ urlString: String?, initials: String) -> some View {
        Group {
            if let urlString, !urlString.isEmpty {
                DateHubCachedRemoteImage(urlString: urlString, contentMode: .fill)
            } else {
                ZStack {
                    LinearGradient(colors: [BlindDateTheme.rose, .purple], startPoint: .topLeading, endPoint: .bottomTrailing)
                    Text(initials)
                        .font(.title2.weight(.bold))
                        .foregroundStyle(.white)
                }
            }
        }
        .frame(width: 96, height: 96)
        .clipShape(Circle())
        .overlay(Circle().stroke(.white, lineWidth: 3))
    }
}
