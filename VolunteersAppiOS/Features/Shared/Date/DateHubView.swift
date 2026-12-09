import SwiftUI
import PhotosUI
import UIKit

struct DateHubView: View {
    private enum DateDestination {
        case datingLoop
        case blindDate
    }

    let user: AppSessionUser
    @EnvironmentObject private var deepLinkManager: DeepLinkManager
    @State private var viewModel: DateHubViewModel

    @State private var datingPhotoItems: [PhotosPickerItem] = []
    @State private var blindMediaItems: [PhotosPickerItem] = []
    @State private var datingPhotoData: [Data] = []
    @State private var blindMediaDrafts: [DateMediaUpload] = []

    @State private var showAgeDialog = false
    @State private var showPreferenceDialog = false
    @State private var showDeleteDatingProfileConfirm = false
    @State private var ageInput = ""
    @State private var pendingDestination: DateDestination?
    @State private var showDatingLoopScreen = false
    @State private var showBlindDateScreen = false
    @State private var showDatingProfileEditor = false
    @State private var showBlindProfileEditor = false
    @AppStorage("dating.loopMode") private var datingLoopModeRaw = DatingLoopMode.swipe.rawValue
    @State private var selectedDatingMember: DatingProfileRecord?
    @State private var selectedBlindMember: BlindDateProfileRecord?
    @State private var datingPhotoGallery: DatePhotoGalleryContext?
    @State private var presentedDatingMatch: DatingMatchCelebration?
    @State private var datingMatchChatToOpen: DatingMatchCelebration?
    @State private var datingChatRoute: DatingChatRoute?
    @State private var showDatingLikesYou = false
    @State private var blindDateFocusUid: String?
    @State private var hasCompletedInitialLoad = false
    @State private var reportTarget: DatingReportTarget?

    init(user: AppSessionUser) {
        self.user = user
        _viewModel = State(initialValue: DateHubViewModel(user: user))
    }

    private var selectedDatingPreviewImages: [UIImage] {
        datingPhotoData.compactMap(UIImage.init(data:))
    }

    private var selectedBlindPreviewImages: [UIImage] {
        blindMediaDrafts.compactMap { UIImage(data: $0.data) }
    }

    var body: some View {
        withDatingMatchFlow(withSharedAlerts(
            ScrollView {
                DatingHubDashboardView(
                    viewModel: viewModel,
                    onOpenDatingLoop: { openDestination(.datingLoop) },
                    onOpenBlindDate: { openDestination(.blindDate) }
                )
                .padding(.horizontal, 16)
                .padding(.top, 12)
                .padding(.bottom, 24)
            }
            .background(
                ZStack {
                    Color(.systemGroupedBackground)
                    LinearGradient(
                        colors: [Color.pink.opacity(0.10), Color.blue.opacity(0.06), .clear],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                }
                .ignoresSafeArea()
            )
            .navigationTitle("Dating Hub")
            .navigationBarTitleDisplayMode(.inline)
            .task {
                viewModel.startRealtimeObserversIfNeeded()
                if !hasCompletedInitialLoad {
                    await viewModel.refresh()
                    hasCompletedInitialLoad = true
                }
                handlePendingDeepLinkIfNeeded()
            }
            .onDisappear {
                // Pushed Dating Loop / Blind Date screens and chats rely on the hub's listeners.
                guard !isShowingHubDestination else { return }
                viewModel.stopRealtimeObservers()
            }
            .refreshable { await viewModel.refresh() }
            .onReceive(deepLinkManager.$pendingRequest) { _ in
                handlePendingDeepLinkIfNeeded()
            }
            .onChange(of: viewModel.hasLoadedDatingProfiles) { _, _ in
                handlePendingDeepLinkIfNeeded()
            }
            .onChange(of: showDatingProfileEditor || showBlindProfileEditor) { _, isOpen in
                viewModel.isProfileEditorOpen = isOpen
            }
            .onChange(of: datingPhotoItems) { _, items in
                Task {
                    let loaded = await loadPhotoData(from: items)
                    guard items == datingPhotoItems else { return }
                    // Previews are removed by index, so they must stay aligned with the picker selection.
                    if loaded.contains(where: { $0 == nil }) {
                        datingPhotoItems = zip(items, loaded).compactMap { $1 == nil ? nil : $0 }
                        viewModel.errorMessage = "Some photos couldn't be loaded and were skipped."
                        return
                    }
                    datingPhotoData = loaded.compactMap { $0 }
                    viewModel.pendingDatingPhotoCount = datingPhotoData.count
                }
            }
            .onChange(of: blindMediaItems) { _, items in
                Task { blindMediaDrafts = await loadMediaUploads(from: items) }
            }
            .navigationDestination(isPresented: $showDatingLoopScreen) {
                datingLoopScreen
            }
            .navigationDestination(isPresented: $showDatingProfileEditor) {
                datingProfileEditorScreen
            }
            .sheet(item: $selectedDatingMember) { profile in
                NavigationStack {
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
                            Task {
                                await viewModel.blockDatingProfile(profile)
                                selectedDatingMember = nil
                            }
                        },
                        onOpenGallery: { urls, index in
                            selectedDatingMember = nil
                            datingPhotoGallery = DatePhotoGalleryContext(
                                urls: urls,
                                startIndex: index,
                                title: profile.displayName
                            )
                        },
                        onOpenChat: {
                            selectedDatingMember = nil
                            openDatingMatchChat(profile)
                        },
                        viewerInterests: Set(viewModel.myDatingProfile?.interests ?? []),
                        superLikedYou: viewModel.superLikedMe(profile.uid),
                        receivedComment: viewModel.datingComment(from: profile.uid),
                        onSendComment: { await viewModel.sendDatingComment(to: profile.uid, text: $0) }
                    )
                    .toolbar {
                        ToolbarItem(placement: .topBarLeading) {
                            DatingSafetyMenu(
                                name: profile.displayName,
                                isBlocked: viewModel.isBlockedDatingProfile(profile.uid),
                                onReport: {
                                    reportTarget = DatingReportTarget(uid: profile.uid, name: profile.displayName, source: .datingLoop)
                                },
                                onBlock: {
                                    Task {
                                        await viewModel.blockDatingProfile(profile)
                                        selectedDatingMember = nil
                                    }
                                }
                            )
                        }
                        ToolbarItem(placement: .topBarTrailing) {
                            Button("Done") { selectedDatingMember = nil }
                        }
                    }
                    .sheet(item: $reportTarget) { target in
                        reportSheet(for: target) {
                            await viewModel.blockDatingProfile(profile)
                            selectedDatingMember = nil
                        }
                    }
                }
                .dateHubErrorAlert(viewModel)
            }
            .sheet(item: $selectedBlindMember) { profile in
                NavigationStack {
                    BlindDateMemberProfileView(
                        profile: profile,
                        inviteState: viewModel.blindInviteState(for: profile.userId),
                        isSendingInvite: viewModel.isSendingBlindInvitation(to: profile.userId),
                        canSend: viewModel.canSendBlindInvitation(to: profile.userId),
                        onSendInvitation: {
                            Task { await viewModel.sendBlindInvitation(to: profile.userId) }
                        },
                        onOpenGallery: { urls, index in
                            selectedBlindMember = nil
                            datingPhotoGallery = DatePhotoGalleryContext(
                                urls: urls,
                                startIndex: index,
                                title: profile.displayName
                            )
                        }
                    )
                    .toolbar {
                        ToolbarItem(placement: .topBarLeading) {
                            DatingSafetyMenu(
                                name: profile.displayName,
                                isBlocked: viewModel.isBlockedDatingProfile(profile.userId),
                                onReport: {
                                    reportTarget = DatingReportTarget(uid: profile.userId, name: profile.displayName, source: .blindDate)
                                },
                                onBlock: {
                                    Task {
                                        await viewModel.blockBlindMember(profile)
                                        selectedBlindMember = nil
                                    }
                                }
                            )
                        }
                        ToolbarItem(placement: .topBarTrailing) {
                            Button("Done") { selectedBlindMember = nil }
                        }
                    }
                    .sheet(item: $reportTarget) { target in
                        reportSheet(for: target) {
                            await viewModel.blockBlindMember(profile)
                            selectedBlindMember = nil
                        }
                    }
                }
                .environment(\.colorScheme, .dark)
                .dateHubErrorAlert(viewModel)
            }
            .fullScreenCover(item: $datingPhotoGallery) { context in
                DatePhotoGalleryView(
                    urls: context.urls,
                    startIndex: context.startIndex,
                    title: context.title,
                    onClose: { datingPhotoGallery = nil }
                )
            }
            .navigationDestination(isPresented: $showBlindDateScreen) {
                blindDateScreen
            }
            .navigationDestination(isPresented: $showBlindProfileEditor) {
                blindProfileEditorScreen
            }
        ))
    }

    private func withDatingMatchFlow<Content: View>(_ content: Content) -> some View {
        content
            .fullScreenCover(item: $presentedDatingMatch, onDismiss: handleDatingMatchDismissed) { match in
                DatingMatchView(
                    match: match,
                    myProfile: viewModel.myDatingProfile,
                    hasActiveBlindPass: viewModel.hasActiveBlindPass,
                    onSendMessage: {
                        datingMatchChatToOpen = match
                        presentedDatingMatch = nil
                    },
                    onKeepSwiping: { presentedDatingMatch = nil }
                )
            }
            .onChange(of: viewModel.datingMatchCelebration?.id) { _, newId in
                guard newId != nil, let match = viewModel.datingMatchCelebration else { return }
                if selectedDatingMember != nil || showDatingLikesYou {
                    selectedDatingMember = nil
                    showDatingLikesYou = false
                    Task {
                        try? await Task.sleep(for: .milliseconds(500))
                        presentedDatingMatch = match
                    }
                } else {
                    presentedDatingMatch = match
                }
            }
            .navigationDestination(item: $datingChatRoute) { route in
                ConversationDetailView(user: user, conversationId: route.id)
            }
            .sheet(isPresented: $showDatingLikesYou) {
                DatingLikesYouSheet(user: user, viewModel: viewModel)
                    .dateHubErrorAlert(viewModel)
            }
    }

    private func handleDatingMatchDismissed() {
        viewModel.datingMatchCelebration = nil
        guard let match = datingMatchChatToOpen else { return }
        datingMatchChatToOpen = nil
        openDatingMatchChat(match.profile, knownChatId: match.chatId)
    }

    /// Matches chat on Blind Date; only an existing chat opens directly.
    private func openDatingMatchChat(_ profile: DatingProfileRecord, knownChatId: String? = nil) {
        Task {
            var chatId = knownChatId
            if chatId == nil, case .chatReady(let blindChatId) = viewModel.blindPairStage(for: profile.uid) {
                chatId = blindChatId
            }
            if chatId == nil {
                chatId = await viewModel.resolveDatingMatchChatId(for: profile.uid)
            }
            if chatId == nil, viewModel.hasActiveBlindPass {
                await viewModel.refreshPartnerBlindStatuses()
                let stage = viewModel.blindPairStage(for: profile.uid)
                if stage == .readyToStart || stage == .partnerInvitedYou {
                    chatId = await viewModel.startBlindDateChat(with: profile.uid)
                }
            }
            if let chatId {
                datingChatRoute = DatingChatRoute(id: chatId)
            } else {
                openBlindDate(focusing: profile.uid)
            }
        }
    }

    private func openBlindDate(focusing uid: String?) {
        blindDateFocusUid = uid
        guard showDatingLoopScreen else {
            openDestination(.blindDate)
            return
        }
        showDatingLoopScreen = false
        Task {
            try? await Task.sleep(for: .milliseconds(450))
            openDestination(.blindDate)
        }
    }

    private func withSharedAlerts<Content: View>(_ content: Content) -> some View {
        content
            .alert("Error", isPresented: Binding(
                get: { viewModel.errorMessage != nil },
                set: { if !$0 { viewModel.errorMessage = nil } }
            )) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(viewModel.errorMessage ?? "Unknown error")
            }
            .alert("Age Verification", isPresented: $showAgeDialog) {
                TextField("Enter age", text: $ageInput)
                    .keyboardType(.numberPad)
                Button("Continue") {
                    let age = Int(ageInput.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0
                    viewModel.verifyAge(age)
                    ageInput = ""

                    guard viewModel.hasVerifiedAge else {
                        pendingDestination = nil
                        viewModel.statusMessage = viewModel.canAccessDating
                            ? "You must be 18+ to access this section."
                            : viewModel.datingAccessDeniedMessage
                        return
                    }

                    guard let pendingDestination else { return }
                    switch pendingDestination {
                    case .datingLoop:
                        present(.datingLoop)
                    case .blindDate:
                        if viewModel.hasDatingPreferences {
                            present(.blindDate)
                        } else {
                            showPreferenceDialog = true
                        }
                    }
                    self.pendingDestination = nil
                }
                Button("Cancel", role: .cancel) {
                    pendingDestination = nil
                    ageInput = ""
                }
            } message: {
                Text("To access Dating Loop and Blind Date, confirm you are 18 or older.")
            }
            .alert("Dating Profile Required", isPresented: $showPreferenceDialog) {
                Button("Open Dating Loop") {
                    pendingDestination = nil
                    handleDateGateResult(viewModel.gateDatingLoopFlow(), destination: .datingLoop)
                }
                Button("Cancel", role: .cancel) {
                    pendingDestination = nil
                }
            } message: {
                Text("Blind Date requires an active dating profile with your preferences.")
            }
            .alert("Delete Dating Profile", isPresented: $showDeleteDatingProfileConfirm) {
                Button("Delete", role: .destructive) {
                    Task { await viewModel.deleteDatingProfile() }
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("This removes your Dating Loop profile.")
            }
    }

    private func reportSheet(
        for target: DatingReportTarget,
        block: @escaping () async -> Void
    ) -> some View {
        DatingReportSheet(
            target: target,
            isAlreadyBlocked: viewModel.isBlockedDatingProfile(target.uid)
        ) { reason, details, alsoBlock in
            let didReport = await viewModel.reportMember(
                uid: target.uid,
                name: target.name,
                reason: reason,
                details: details,
                source: target.source
            )
            if didReport && alsoBlock {
                await block()
            }
            return didReport
        }
        .dateHubErrorAlert(viewModel)
    }

    private var isShowingHubDestination: Bool {
        showDatingLoopScreen
            || showBlindDateScreen
            || showDatingProfileEditor
            || showBlindProfileEditor
            || datingChatRoute != nil
    }

    /// Only one hub destination is pushed at a time; switching waits for the pop to finish.
    private func present(_ destination: DateDestination) {
        let isOtherShowing: Bool
        switch destination {
        case .datingLoop:
            if showDatingLoopScreen { return }
            isOtherShowing = showBlindDateScreen || showBlindProfileEditor
            showBlindDateScreen = false
            showBlindProfileEditor = false
        case .blindDate:
            if showBlindDateScreen { return }
            isOtherShowing = showDatingLoopScreen || showDatingProfileEditor
            showDatingLoopScreen = false
            showDatingProfileEditor = false
        }
        guard isOtherShowing else {
            setPresented(destination)
            return
        }
        Task {
            try? await Task.sleep(for: .milliseconds(450))
            setPresented(destination)
        }
    }

    private func setPresented(_ destination: DateDestination) {
        switch destination {
        case .datingLoop:
            showDatingLoopScreen = true
        case .blindDate:
            showBlindDateScreen = true
        }
    }

    private func openDestination(_ destination: DateDestination) {
        switch destination {
        case .datingLoop:
            handleDateGateResult(viewModel.gateDatingLoopFlow(), destination: .datingLoop)
        case .blindDate:
            guard viewModel.isBlindDateEnabled else {
                viewModel.errorMessage = "Blind Date is temporarily unavailable."
                return
            }
            handleDateGateResult(viewModel.gateBlindDateFlow(), destination: .blindDate)
        }
    }

    private func handleDateGateResult(_ result: DateGateResult, destination: DateDestination) {
        switch result {
        case .proceed:
            present(destination)
        case .requireAge:
            pendingDestination = destination
            showAgeDialog = true
        case .requirePreferences:
            showPreferenceDialog = true
        case .accessDenied:
            pendingDestination = nil
            viewModel.errorMessage = viewModel.datingAccessDeniedMessage
        }
    }

    private func handlePendingDeepLinkIfNeeded() {
        guard let request = deepLinkManager.pendingRequest else { return }
        // Gates read access flags and the dating profile; deciding before they load would bounce valid users.
        guard hasCompletedInitialLoad, viewModel.hasLoadedDatingProfiles else { return }
        switch request.destination {
        case .datingLoop:
            openDatingLoopFromDeepLink()
            deepLinkManager.consume(requestId: request.id)
        case .blindDate:
            openBlindDateFromDeepLink()
            deepLinkManager.consume(requestId: request.id)
        case .liveSession:
            break
        case .mindLoom:
            break
        case .stripeConnectOnboarding:
            break
        }
    }

    private func openDatingLoopFromDeepLink() {
        handleDateGateResult(viewModel.gateDatingLoopFlow(), destination: .datingLoop)
    }

    private func openBlindDateFromDeepLink() {
        guard viewModel.isBlindDateEnabled else {
            viewModel.errorMessage = "Blind Date is temporarily unavailable."
            return
        }
        handleDateGateResult(viewModel.gateBlindDateFlow(), destination: .blindDate)
    }

    @ViewBuilder
    private func destinationHeroCard(
        title: String,
        subtitle: String,
        icon: String,
        tint: Color
    ) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 20, weight: .bold))
                .foregroundStyle(tint)
                .frame(width: 40, height: 40)
                .background(Circle().fill(tint.opacity(0.16)))
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(.headline.weight(.semibold))
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(Color(.secondarySystemGroupedBackground))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .stroke(tint.opacity(0.18), lineWidth: 1)
        )
    }

    @ViewBuilder
    private var datingLoopScreenContent: some View {
        if DatingLoopMode(rawValue: datingLoopModeRaw) ?? .swipe == .swipe {
            datingLoopBrowseFeed
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .padding(.bottom, 12)
        } else {
            ScrollView {
                VStack(spacing: 16) {
                    if let status = viewModel.statusMessage, !status.isEmpty {
                        Text(status)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }

                    datingLoopBrowseFeed
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .padding(.bottom, 28)
            }
        }
    }

    private var datingLoopScreen: some View {
        withSharedAlerts(
            datingLoopScreenContent
            .refreshable { await viewModel.refresh() }
            .overlay(alignment: .bottom) {
                if let toast = viewModel.datingLoopToastMessage {
                    DateHubSharedViews.datingLoopToast(toast)
                        .padding(.bottom, datingLoopModeRaw == DatingLoopMode.swipe.rawValue ? 96 : 12)
                }
            }
            .animation(.easeInOut(duration: 0.2), value: viewModel.datingLoopToastMessage)
            .background(
                ZStack {
                    Color(.systemGroupedBackground)
                    LinearGradient(
                        colors: [Color.pink.opacity(0.08), .clear],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                }
                .ignoresSafeArea()
            )
            .navigationTitle("Dating Loop")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    ShareLink(item: DatingLoopShareSupport.shareMessage(referrerUid: user.uid)) {
                        Image(systemName: "square.and.arrow.up")
                    }
                    .accessibilityLabel("Share Dating Loop")

                    if viewModel.datingProfileCompleteness.fraction < 1 {
                        Text(viewModel.datingProfileCompleteness.percentLabel)
                            .font(.caption.weight(.bold))
                            .foregroundStyle(.pink)
                            .accessibilityLabel("Profile completeness \(viewModel.datingProfileCompleteness.percentLabel)")
                    }

                    Button {
                        showDatingProfileEditor = true
                    } label: {
                        Image(systemName: "person.crop.circle")
                    }
                    .accessibilityLabel("Open Dating Profile")

                    NavigationLink {
                        AIAssistantView(context: .dating)
                    } label: {
                        Image(systemName: "sparkles")
                    }
                    .accessibilityLabel("Open Dating Loop AI")
                }
            }
        )
    }

    private var datingProfileEditorScreen: some View {
        withSharedAlerts(
            List {
                Section {
                    DateHubSharedViews.destinationHeroCard(
                        title: "Dating Profile",
                        subtitle: "Create or update your profile details and photos.",
                        icon: "person.crop.circle.fill",
                        tint: .pink
                    )
                }
                DatingProfileEditorView(
                    viewModel: viewModel,
                    photoItems: $datingPhotoItems,
                    previewImages: selectedDatingPreviewImages,
                    onSave: {
                        Task {
                            await viewModel.saveDatingProfile(newImageData: datingPhotoData)
                            if viewModel.errorMessage == nil {
                                datingPhotoData = []
                                datingPhotoItems = []
                                viewModel.pendingDatingPhotoCount = 0
                                showDatingProfileEditor = false
                            }
                        }
                    },
                    onRequireAge: {
                        pendingDestination = nil
                        showAgeDialog = true
                    },
                    onDeleteConfirm: {
                        showDeleteDatingProfileConfirm = true
                    }
                )
            }
            .navigationTitle("Dating Profile")
            .navigationBarTitleDisplayMode(.inline)
        )
    }

    private var blindDateScreen: some View {
        BlindDateHomeView(
            user: user,
            viewModel: viewModel,
            focusPartnerId: blindDateFocusUid,
            onOpenChat: { datingChatRoute = DatingChatRoute(id: $0) },
            onOpenBlindMember: { selectedBlindMember = $0 },
            onOpenDatingProfile: { selectedDatingMember = $0 }
        )
        .alert("Error", isPresented: Binding(
            get: { viewModel.errorMessage != nil },
            set: { if !$0 { viewModel.errorMessage = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(viewModel.errorMessage ?? "Unknown error")
        }
        .navigationTitle("Blind Date")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                ShareLink(item: blindDateShareMessage) {
                    Image(systemName: "square.and.arrow.up")
                }
                .accessibilityLabel("Share Blind Date Invitation")

                if viewModel.blindStatus == .active || viewModel.blindStatus == .matched {
                    Button {
                        showBlindProfileEditor = true
                    } label: {
                        Image(systemName: "person.crop.circle")
                    }
                    .accessibilityLabel("Edit Blind Date Profile")
                }

                NavigationLink {
                    AIAssistantView(context: .dating)
                } label: {
                    Image(systemName: "sparkles")
                }
                .accessibilityLabel("Open Blind Date AI")
            }
        }
        .onDisappear { blindDateFocusUid = nil }
    }

    private var blindProfileEditorScreen: some View {
        withSharedAlerts(
            List {
                Section {
                    destinationHeroCard(
                        title: "Blind Date Profile",
                        subtitle: viewModel.hasBlindProfile
                            ? "Update your photos, videos, bio, and preferences."
                            : "Set your details first, then continue to payment when required.",
                        icon: "person.crop.square.fill",
                        tint: .purple
                    )
                }

                if viewModel.blindStatus == .active || viewModel.blindStatus == .matched {
                    BlindDateProfileEditorView(
                        viewModel: viewModel,
                        mediaItems: $blindMediaItems,
                        previewImages: selectedBlindPreviewImages,
                        onSave: {
                            Task {
                                await viewModel.saveBlindDateProfile(newMedia: blindMediaDrafts)
                                if viewModel.errorMessage == nil {
                                    blindMediaDrafts = []
                                    blindMediaItems = []
                                }
                            }
                        }
                    )

                    if viewModel.blindStatus == .active {
                        Section {
                            Text("A Blind Date pass stays active only while your Dating Loop profile remains eligible. Leaving hides you from discovery immediately.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Button("Leave Blind Date", role: .destructive) {
                                Task { await viewModel.leaveBlindDate() }
                            }
                            .disabled(viewModel.isProcessingBlindPayment)
                        }
                    }

                    Section("Blind Date Screen") {
                        loopContentCard(tint: .purple) {
                            if viewModel.blindStatus == .matched {
                                Text("You are matched. Profile edits stay saved if you rejoin the browse pool.")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            } else {
                                Text("Your matches, invites, and the pool are on the Blind Date screen.")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }

                            Button("Open Blind Date Screen") {
                                showBlindProfileEditor = false
                                showBlindDateScreen = true
                            }
                            .buttonStyle(.bordered)
                            .tint(.purple)
                        }
                        .listRowInsets(EdgeInsets(top: 8, leading: 0, bottom: 8, trailing: 0))
                        .listRowBackground(Color.clear)
                    }
                } else {
                    Section {
                        Text("Your Blind Date profile uses your Dating Loop photos and bio. Get a pass on the Blind Date screen to activate it.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .navigationTitle("Blind Date Profile")
            .navigationBarTitleDisplayMode(.inline)
        )
    }

    @ViewBuilder
    private var datingLoopBrowseFeed: some View {
        DatingLoopBrowseView(
            user: user,
            viewModel: viewModel,
            modeRaw: $datingLoopModeRaw,
            selectedMember: $selectedDatingMember,
            onOpenProfileEditor: { showDatingProfileEditor = true },
            onOpenMatch: { openDatingMatchChat($0) },
            onOpenLikesYou: { showDatingLikesYou = true }
        )
    }

    @ViewBuilder
    private func loopContentCard<Content: View>(
        tint: Color,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            content()
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(Color(.secondarySystemGroupedBackground).opacity(0.94))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(tint.opacity(0.16), lineWidth: 1)
        )
        .shadow(color: tint.opacity(0.06), radius: 10, x: 0, y: 6)
    }

    private var blindDateShareMessage: String {
        """
        Join me on Volunteers App.
        Download the app here: https://softsolutionstech.com

        After install:
        1. Open the app and sign in.
        2. Go to Community Hub.
        3. Open Dating Hub.
        4. Tap Blind Date.
        """
    }

    private func loadPhotoData(from items: [PhotosPickerItem]) async -> [Data?] {
        var loaded: [Data?] = []
        for item in items {
            let data = try? await item.loadTransferable(type: Data.self)
            loaded.append(data.flatMap { UIImage(data: $0) == nil ? nil : $0 })
        }
        return loaded
    }

    private func loadMediaUploads(from items: [PhotosPickerItem]) async -> [DateMediaUpload] {
        var uploads: [DateMediaUpload] = []
        for item in items {
            guard let data = try? await item.loadTransferable(type: Data.self) else { continue }
            let types = item.supportedContentTypes.map { $0.identifier.lowercased() }
            let isVideo = types.contains(where: {
                $0.contains("movie") || $0.contains("video") || $0.contains("mpeg")
            })
            if isVideo {
                let ext = types.contains(where: { $0.contains("quicktime") }) ? "mov" : "mp4"
                let mime = ext == "mov" ? "video/quicktime" : "video/mp4"
                uploads.append(DateMediaUpload(data: data, fileExtension: ext, contentType: mime))
            } else if let image = UIImage(data: data), let jpeg = image.jpegData(compressionQuality: 0.88) {
                uploads.append(DateMediaUpload(data: jpeg, fileExtension: "jpg", contentType: "image/jpeg"))
            } else {
                uploads.append(DateMediaUpload(data: data, fileExtension: "jpg", contentType: "image/jpeg"))
            }
        }
        return uploads
    }
}
