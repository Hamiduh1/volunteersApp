import SwiftUI
import PhotosUI
import UIKit

struct DateHubView: View {
    private enum DateDestination {
        case datingLoop
        case blindDate
    }

    private enum BlindPagerTab: String, CaseIterable, Identifiable {
        case browse = "Browse"
        case invitations = "Invitations"
        case timeline = "Timeline"

        var id: String { rawValue }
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
    @State private var showBlindJoinConfirm = false
    @State private var showBlindRejoinConfirm = false
    @State private var showDeleteDatingProfileConfirm = false
    @State private var ageInput = ""
    @State private var pendingDestination: DateDestination?
    @State private var showDatingLoopScreen = false
    @State private var showBlindDateScreen = false
    @State private var showBlindDatePaymentScreen = false
    @State private var showDatingProfileEditor = false
    @State private var showBlindProfileEditor = false
    @State private var blindPagerTab: BlindPagerTab = .browse
    @AppStorage("dating.loopMode") private var datingLoopModeRaw = DatingLoopMode.swipe.rawValue
    @AppStorage("blind.feedLayout") private var blindFeedLayoutRaw = DateFeedLayout.browse.rawValue
    @State private var selectedDatingMember: DatingProfileRecord?
    @State private var selectedBlindMember: BlindDateProfileRecord?
    @State private var datingPhotoGallery: DatePhotoGalleryContext?
    @State private var presentedDatingMatch: DatingMatchCelebration?
    @State private var datingMatchChatToOpen: DatingMatchCelebration?
    @State private var datingChatRoute: DatingChatRoute?
    @State private var showDatingLikesYou = false

    private var blindFeedLayout: DateFeedLayout {
        DateFeedLayout(rawValue: blindFeedLayoutRaw) ?? .browse
    }

    private let dateDiscoverColumns = Array(repeating: GridItem(.flexible(), spacing: 6), count: 3)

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

    private var totalDatingMediaCount: Int {
        viewModel.filteredDatingProfiles.reduce(0) { $0 + $1.imageUrls.count }
    }

    private var filteredBlindMediaCount: Int {
        viewModel.filteredBlindProfiles.reduce(0) { $0 + $1.normalizedMediaURLs.count }
    }

    private func completeBlindDateJoin(using fundingPreference: BlindDateFundingPreference) async {
        await viewModel.joinBlindDate(
            newMediaData: blindMediaDrafts,
            fundingPreference: fundingPreference
        )
        if viewModel.errorMessage == nil {
            blindMediaDrafts = []
            blindMediaItems = []
            showBlindDatePaymentScreen = false
            showBlindProfileEditor = false
        }
    }

    private func completeBlindDateRejoin(using fundingPreference: BlindDateFundingPreference) async {
        await viewModel.rejoinBlindDate(fundingPreference: fundingPreference)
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
                LinearGradient(
                    colors: [
                        Color(red: 0.98, green: 0.95, blue: 0.98),
                        Color(red: 0.95, green: 0.97, blue: 1.00),
                        Color(.secondarySystemGroupedBackground).opacity(0.55)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .ignoresSafeArea()
            )
            .navigationTitle("Dating Hub")
            .navigationBarTitleDisplayMode(.inline)
            .task {
                viewModel.startRealtimeObservers()
                await viewModel.refresh()
                handlePendingDeepLinkIfNeeded()
            }
            .onDisappear {
                viewModel.stopRealtimeObservers()
            }
            .refreshable { await viewModel.refresh() }
            .onReceive(deepLinkManager.$pendingRequest) { _ in
                handlePendingDeepLinkIfNeeded()
            }
            .onChange(of: datingPhotoItems) { _, items in
                Task {
                    datingPhotoData = await loadPhotoData(from: items)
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
                        isSendingInvite: viewModel.isSendingDatingInvitation(to: profile.uid),
                        isBlocked: viewModel.isBlockedDatingProfile(profile.uid),
                        onSendChatInvitation: {
                            Task { await viewModel.sendDatingChatInvitation(to: profile.uid) }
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
                        superLikedYou: viewModel.superLikedMe(profile.uid)
                    )
                    .toolbar {
                        ToolbarItem(placement: .topBarTrailing) {
                            Button("Done") { selectedDatingMember = nil }
                        }
                    }
                }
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
                        ToolbarItem(placement: .topBarTrailing) {
                            Button("Done") { selectedBlindMember = nil }
                        }
                    }
                }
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
                .navigationDestination(isPresented: $showBlindDatePaymentScreen) {
                    List {
                        Section {
                            destinationHeroCard(
                                title: "Blind Date Confirmation",
                                subtitle: "Step 2 of 2: review the entry fee and choose a payment method.",
                                icon: "creditcard.and.123",
                                tint: .purple
                            )
                        }
                        
                        Section("Entry Fee Payment") {
                            loopContentCard(tint: .purple) {
                                Label("Payment Summary", systemImage: "list.bullet.rectangle.portrait")
                                    .font(.subheadline.weight(.semibold))
                                
                                paymentInfoRow(
                                    label: "Required fee",
                                    value: viewModel.blindDateEntryFeeDisplay,
                                    emphasis: true
                                )
                                paymentInfoRow(
                                    label: "Payment method",
                                    value: viewModel.blindDateRequiresPayment
                                    ? (viewModel.isStaffExempt ? "Not needed" : viewModel.blindDateFundingLabel)
                                    : "Not needed"
                                )
                                
                                Divider()
                                
                                HStack(spacing: 8) {
                                    Image(systemName: (viewModel.canAffordBlindDateFee || viewModel.isStaffExempt) ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                                        .foregroundStyle((viewModel.canAffordBlindDateFee || viewModel.isStaffExempt) ? .green : .orange)
                                    Text(viewModel.blindDatePaymentReadyLabel)
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(.secondary)
                                }
                                .padding(.horizontal, 10)
                                .padding(.vertical, 8)
                                .background(
                                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                                        .fill(Color(.tertiarySystemGroupedBackground))
                                )
                                
                                Text(
                                    viewModel.isStaffExempt
                                    ? "Staff role exemption is active. No fee will be debited."
                                    : (viewModel.blindDateRequiresPayment
                                       ? "When you continue, choose a saved card or eligible verified mobile money. Card payment activates your profile after approval; mobile money activates it after you approve the phone prompt."
                                       : "No entry fee is configured right now. Your profile becomes active immediately after you confirm.")
                                )
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                
                                Button(viewModel.isLoading ? "Joining..." : viewModel.blindJoinButtonTitle) {
                                    showBlindJoinConfirm = true
                                }
                                .buttonStyle(.borderedProminent)
                                .tint(.purple)
                                .frame(maxWidth: .infinity, minHeight: 46)
                                .disabled(
                                    viewModel.isLoading
                                    || viewModel.profileBio.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                                    || blindMediaDrafts.isEmpty
                                    || !viewModel.canAffordBlindDateFee
                                )
                                
                                if !viewModel.canAffordBlindDateFee && viewModel.blindDateRequiresPayment {
                                    Text("Add a saved card or verified mobile money method in Wallet > Payment Methods before joining.")
                                        .font(.caption)
                                        .foregroundStyle(.red)
                                }
                            }
                            .listRowInsets(EdgeInsets(top: 8, leading: 0, bottom: 8, trailing: 0))
                            .listRowBackground(Color.clear)
                        }
                    }
                    .navigationTitle("Blind Date Confirmation")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .topBarTrailing) {
                            ShareLink(item: blindDateShareMessage) {
                                Image(systemName: "square.and.arrow.up")
                            }
                            .accessibilityLabel("Share Blind Date Invitation")
                        }
                        ToolbarItem(placement: .topBarTrailing) {
                            NavigationLink {
                                AIAssistantView(context: .dating)
                            } label: {
                                Image(systemName: "sparkles")
                            }
                            .accessibilityLabel("Open AI Assistant")
                        }
                    }
                    
                    
            
                }
            
        ))
    }

    private func withDatingMatchFlow<Content: View>(_ content: Content) -> some View {
        content
            .fullScreenCover(item: $presentedDatingMatch, onDismiss: handleDatingMatchDismissed) { match in
                DatingMatchView(
                    match: match,
                    myProfile: viewModel.myDatingProfile,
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
            }
    }

    private func handleDatingMatchDismissed() {
        viewModel.datingMatchCelebration = nil
        guard let match = datingMatchChatToOpen else { return }
        datingMatchChatToOpen = nil
        openDatingMatchChat(match.profile, knownChatId: match.chatId)
    }

    private func openDatingMatchChat(_ profile: DatingProfileRecord, knownChatId: String? = nil) {
        Task {
            var chatId = knownChatId
            if chatId == nil {
                chatId = await viewModel.resolveDatingMatchChatId(for: profile.uid)
            }
            if let chatId {
                datingChatRoute = DatingChatRoute(id: chatId)
            } else {
                viewModel.showDatingLoopToast("Your chat with \(profile.displayName) is in Social Inbox.")
            }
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
                        showDatingLoopScreen = true
                    case .blindDate:
                        if viewModel.hasDatingPreferences {
                            showBlindDateScreen = true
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
            .alert("Confirm Blind Date Join", isPresented: $showBlindJoinConfirm) {
                if viewModel.blindDateRequiresPayment {
                    if viewModel.hasBlindCardFundingSource {
                        Button(BlindDateFundingPreference.stripeCard.buttonTitle) {
                            Task { await completeBlindDateJoin(using: .stripeCard) }
                        }
                    }
                    if viewModel.hasBlindMobileMoneyFundingSource {
                        Button(BlindDateFundingPreference.afriexMobileMoney.buttonTitle) {
                            Task { await completeBlindDateJoin(using: .afriexMobileMoney) }
                        }
                    }
                } else {
                    Button(viewModel.blindJoinConfirmButtonTitle) {
                        Task { await completeBlindDateJoin(using: .stripeCard) }
                    }
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text(viewModel.blindJoinConfirmMessage)
            }
            .alert("Confirm Rejoin", isPresented: $showBlindRejoinConfirm) {
                if viewModel.blindDateRequiresPayment {
                    if viewModel.hasBlindCardFundingSource {
                        Button(BlindDateFundingPreference.stripeCard.buttonTitle) {
                            Task { await completeBlindDateRejoin(using: .stripeCard) }
                        }
                    }
                    if viewModel.hasBlindMobileMoneyFundingSource {
                        Button(BlindDateFundingPreference.afriexMobileMoney.buttonTitle) {
                            Task { await completeBlindDateRejoin(using: .afriexMobileMoney) }
                        }
                    }
                } else {
                    Button(viewModel.blindRejoinConfirmButtonTitle) {
                        Task { await completeBlindDateRejoin(using: .stripeCard) }
                    }
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text(viewModel.blindRejoinConfirmMessage)
            }
            .alert("Delete Dating Profile", isPresented: $showDeleteDatingProfileConfirm) {
                Button("Delete", role: .destructive) {
                    Task { await viewModel.deleteDatingProfile() }
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("This removes your Dating Loop profile.")
            }
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .stroke(Color.indigo.opacity(0.14), lineWidth: 1)
            )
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
            showBlindDatePaymentScreen = false
            switch destination {
            case .datingLoop:
                showDatingLoopScreen = true
            case .blindDate:
                showBlindDateScreen = true
            }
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
        switch request.destination {
        case .datingLoop:
            openDatingLoopFromDeepLink()
            deepLinkManager.consume(requestId: request.id)
        case .blindDate:
            openBlindDateFromDeepLink()
            deepLinkManager.consume(requestId: request.id)
        case .liveSession:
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
                Text("Refreshed experience")
                    .font(.caption2.weight(.semibold))
                    .textCase(.uppercase)
                    .tracking(0.8)
                    .foregroundStyle(tint)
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
            .overlay(alignment: .bottom) {
                if let toast = viewModel.datingLoopToastMessage {
                    DateHubSharedViews.datingLoopToast(toast)
                        .padding(.bottom, datingLoopModeRaw == DatingLoopMode.swipe.rawValue ? 96 : 12)
                }
            }
            .animation(.easeInOut(duration: 0.2), value: viewModel.datingLoopToastMessage)
            .background(
                LinearGradient(
                    colors: [
                        Color(red: 0.98, green: 0.95, blue: 0.98),
                        Color(.secondarySystemGroupedBackground).opacity(0.45)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .ignoresSafeArea()
            )
            .navigationTitle("Dating Loop")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    ShareLink(item: DatingLoopShareSupport.shareMessage(referrerUid: user.uid)) {
                        Image(systemName: "square.and.arrow.up")
                    }
                    .accessibilityLabel("Share Dating Loop Invitation")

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
        withSharedAlerts(
            ScrollView {
                VStack(spacing: 16) {
                    destinationHeroCard(
                        title: "Blind Date",
                        subtitle: "Browse, invite, and match. Tap a profile for the full gallery.",
                        icon: "person.2.circle.fill",
                        tint: .purple
                    )

                    if let status = viewModel.statusMessage, !status.isEmpty {
                        Text(status)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }

                    blindDateScreenContent
                }
                .padding(.horizontal, 16)
                .padding(.top, 12)
                .padding(.bottom, 28)
            }
            .background(
                LinearGradient(
                    colors: [
                        Color(red: 0.97, green: 0.95, blue: 1.0),
                        Color(.secondarySystemGroupedBackground).opacity(0.45)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .ignoresSafeArea()
            )
            .navigationTitle("Blind Date")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    ShareLink(item: blindDateShareMessage) {
                        Image(systemName: "square.and.arrow.up")
                    }
                    .accessibilityLabel("Share Blind Date Invitation")

                    Button {
                        showBlindProfileEditor = true
                    } label: {
                        Image(systemName: "person.crop.circle")
                    }
                    .accessibilityLabel("Open Blind Date Profile")

                    NavigationLink {
                        AIAssistantView(context: .dating)
                    } label: {
                        Image(systemName: "sparkles")
                    }
                    .accessibilityLabel("Open Blind Date AI")
                }
            }
        )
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

                    Section("Blind Date Screen") {
                        loopContentCard(tint: .purple) {
                            if viewModel.blindStatus == .matched {
                                Text("You are matched. Profile edits stay saved if you rejoin the browse pool.")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            } else {
                                Text("Browse, invitations, and timeline are available in Blind Date Screen.")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }

                            Button("Open Blind Date Screen") {
                                blindPagerTab = .browse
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
                    blindDateProfileSection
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
    private var blindDateScreenContent: some View {
        if viewModel.blindStatus == .matched {
            blindDateMatchedContent
        } else if viewModel.blindStatus != .active {
            blindDateJoinRequiredContent
        } else {
            blindDateActiveBrowseContent
        }
    }

    @ViewBuilder
    private var blindDateMatchedContent: some View {
        loopContentCard(tint: .purple) {
            Label("You are matched", systemImage: "checkmark.seal.fill")
                .font(.subheadline.weight(.semibold))
            Text("Matched users move to private chat. Rejoin from your profile when ready.")
                .font(.caption)
                .foregroundStyle(.secondary)
            if let chatId = viewModel.matchedChatId, !chatId.isEmpty {
                NavigationLink("Open Private Chat") {
                    ConversationDetailView(user: user, conversationId: chatId)
                }
                .buttonStyle(.borderedProminent)
                .tint(.purple)
            } else {
                NavigationLink("Open Social Inbox") {
                    ConversationsListView(user: user)
                }
                .buttonStyle(.bordered)
            }
            Button("Open Blind Date Profile") {
                showBlindProfileEditor = true
            }
            .buttonStyle(.bordered)
        }
    }

    @ViewBuilder
    private var blindDateJoinRequiredContent: some View {
        loopContentCard(tint: .purple) {
            Text("Join Blind Date to browse profiles, send invitations, and track your timeline.")
                .font(.caption)
                .foregroundStyle(.secondary)
            Button("Open Blind Date Profile") {
                showBlindProfileEditor = true
            }
            .buttonStyle(.borderedProminent)
            .tint(.purple)
        }
    }

    @ViewBuilder
    private var blindDateActiveBrowseContent: some View {
        let profiles = viewModel.filteredBlindProfiles
        let discoverTiles = DateHubPresentationSupport.blindPhotoTiles(for: profiles)

        loopContentCard(tint: .purple) {
            if let holdMessage = viewModel.blindMatchHoldStatusMessage {
                DateHubSharedViews.statusBanner(holdMessage)
            }

            HStack {
                Text("Sections")
                    .font(.subheadline.weight(.semibold))
                Spacer()
                metaChip(blindPagerTab.rawValue, tint: .purple)
            }

            HStack(spacing: 8) {
                ForEach(BlindPagerTab.allCases) { tab in
                    Button(tab.rawValue) {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            blindPagerTab = tab
                        }
                    }
                    .font(.caption.weight(.semibold))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)
                    .background(
                        Capsule()
                            .fill(blindPagerTab == tab ? Color.purple.opacity(0.2) : Color(.secondarySystemGroupedBackground))
                    )
                    .foregroundStyle(blindPagerTab == tab ? Color.purple : Color.secondary)
                    .buttonStyle(.plain)
                }
            }

            switch blindPagerTab {
            case .browse:
                TextField("Search by name", text: Binding(
                    get: { viewModel.blindSearchQuery },
                    set: { viewModel.updateBlindSearchQuery($0) }
                ))
                .textFieldStyle(.roundedBorder)
                .autocorrectionDisabled()

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(BlindGenderFilter.allCases) { filter in
                            Button(filter.rawValue) {
                                withAnimation(.easeInOut(duration: 0.2)) {
                                    viewModel.updateBlindGenderFilter(filter)
                                }
                            }
                            .font(.caption.weight(.semibold))
                            .padding(.horizontal, 12)
                            .padding(.vertical, 7)
                            .background(
                                Capsule()
                                    .fill(viewModel.blindGenderFilter == filter ? Color.purple.opacity(0.2) : Color(.secondarySystemGroupedBackground))
                            )
                            .foregroundStyle(viewModel.blindGenderFilter == filter ? Color.purple : Color.secondary)
                            .buttonStyle(.plain)
                        }
                    }
                }

                HStack(alignment: .firstTextBaseline) {
                    Text(blindFeedLayout == .browse ? "Profiles" : "Discover")
                        .font(.headline.weight(.semibold))
                    Spacer(minLength: 0)
                    Text(blindFeedLayout == .browse ? "\(profiles.count)" : "\(discoverTiles.count)")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                }

                Picker("Blind browse", selection: $blindFeedLayoutRaw) {
                    ForEach(DateFeedLayout.allCases) { layout in
                        Text(layout.tabTitle(forBlindDate: true)).tag(layout.rawValue)
                    }
                }
                .pickerStyle(.segmented)

                if profiles.isEmpty {
                    Label("No active profiles match your filter.", systemImage: "line.3.horizontal.decrease.circle")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.secondary)
                } else if blindFeedLayout == .discover {
                    LazyVGrid(columns: dateDiscoverColumns, spacing: 6) {
                        ForEach(discoverTiles) { tile in
                            Button {
                                selectedBlindMember = tile.profile
                            } label: {
                                DatePhotoDiscoverTile(
                                    imageURL: tile.imageURL,
                                    name: tile.profile.displayName,
                                    accent: .purple
                                )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                } else {
                    LazyVStack(spacing: 12) {
                        ForEach(profiles) { profile in
                            blindPeopleCollectionCard(profile)
                        }
                    }
                }

            case .invitations:
                if viewModel.receivedInvitations.isEmpty && viewModel.sentInvitations.isEmpty {
                    Label("No invitation activity yet.", systemImage: "envelope.badge")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.secondary)
                } else {
                    if !viewModel.receivedInvitations.isEmpty {
                        Text("Incoming")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                        ForEach(viewModel.receivedInvitations) { invite in
                            invitationActivityCard(invite, isIncoming: true)
                        }
                    }
                    if !viewModel.sentInvitations.isEmpty {
                        Text("Outgoing")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                        ForEach(viewModel.sentInvitations) { invite in
                            invitationActivityCard(invite, isIncoming: false)
                        }
                    }
                }

            case .timeline:
                if viewModel.invitationTimeline.isEmpty {
                    Label("No timeline activity yet.", systemImage: "timeline.selection")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(viewModel.invitationTimeline) { item in
                        timelineActivityCard(item)
                    }
                }
            }

            Button("Edit Blind Date Profile") {
                showBlindProfileEditor = true
            }
            .buttonStyle(.bordered)
            .tint(.purple)
        }
    }

    @ViewBuilder
    private func blindPeopleCollectionCard(_ profile: BlindDateProfileRecord) -> some View {
        let urls = profile.normalizedMediaURLs
        let previewURLs = Array(urls.prefix(6))
        let remaining = max(0, urls.count - previewURLs.count)

        VStack(alignment: .leading, spacing: 14) {
            NavigationLink {
                BlindDateMemberProfileView(
                    profile: profile,
                    inviteState: viewModel.blindInviteState(for: profile.userId),
                    isSendingInvite: viewModel.isSendingBlindInvitation(to: profile.userId),
                    canSend: viewModel.canSendBlindInvitation(to: profile.userId),
                    onSendInvitation: {
                        Task { await viewModel.sendBlindInvitation(to: profile.userId) }
                    },
                    onOpenGallery: { galleryURLs, index in
                        datingPhotoGallery = DatePhotoGalleryContext(
                            urls: galleryURLs,
                            startIndex: index,
                            title: profile.displayName
                        )
                    }
                )
            } label: {
                blindPeopleCollectionHeader(profile)
            }
            .buttonStyle(.plain)

            if !previewURLs.isEmpty {
                LazyVGrid(columns: dateDiscoverColumns, spacing: 6) {
                    ForEach(Array(previewURLs.enumerated()), id: \.offset) { index, url in
                        Button {
                            datingPhotoGallery = DatePhotoGalleryContext(
                                urls: urls,
                                startIndex: index,
                                title: profile.displayName
                            )
                        } label: {
                            ZStack(alignment: .bottomTrailing) {
                                MarketplaceProfileGridTile(
                                    media: DateHubPresentationSupport.mediaRecord(for: url),
                                    price: nil
                                )
                                if index == previewURLs.count - 1, remaining > 0 {
                                    Text("+\(remaining)")
                                        .font(.caption.weight(.bold))
                                        .foregroundStyle(.white)
                                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                                        .background(Color.black.opacity(0.45))
                                }
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            Button {
                selectedBlindMember = profile
            } label: {
                BlindDateCompactProfileCard(profile: profile, badge: profile.status.capitalized)
            }
            .buttonStyle(.plain)
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .fill(Color.white.opacity(0.62))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .stroke(Color.purple.opacity(0.14), lineWidth: 1)
        )
    }

    @ViewBuilder
    private func blindPeopleCollectionHeader(_ profile: BlindDateProfileRecord) -> some View {
        HStack(spacing: 12) {
            ZStack {
                Circle()
                    .fill(
                        LinearGradient(
                            colors: [Color.purple.opacity(0.85), Color.indigo.opacity(0.75)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                Text(profile.profileInitials)
                    .font(.headline.weight(.bold))
                    .foregroundStyle(.white)
            }
            .frame(width: 42, height: 42)

            VStack(alignment: .leading, spacing: 4) {
                Text(profile.displayName)
                    .font(.headline.weight(.semibold))
                Text("\(profile.normalizedMediaURLs.count) photos")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer(minLength: 0)

            Image(systemName: "chevron.right")
                .font(.caption.weight(.bold))
                .foregroundStyle(.tertiary)
        }
    }

    @ViewBuilder
    private var datingDataSection: some View {
        Section("Dating Loop") {
            loopContentCard(tint: .pink) {
                sectionHeader(
                    eyebrow: "Your setup",
                    title: viewModel.hasDatingProfile ? "Your profile is ready to be seen" : "Create your profile before you browse seriously",
                    subtitle: "Use the top-right profile button to create or refine your Dating Loop profile without leaving this flow."
                )

                Button("Open Dating Profile") {
                    showDatingProfileEditor = true
                }
                .buttonStyle(.borderedProminent)
                .tint(.pink)
            }
            .listRowInsets(EdgeInsets(top: 8, leading: 0, bottom: 8, trailing: 0))
            .listRowBackground(Color.clear)

            if !viewModel.filteredDatingProfiles.isEmpty {
                collectionDigestCard(
                    eyebrow: "Preference matches",
                    title: "Dating Loop is filtered to your preferences",
                    subtitle: "Profiles shown here match your gender and looking-for settings.",
                    primaryValue: "\(viewModel.filteredDatingProfiles.count)",
                    primaryLabel: "Matches",
                    secondaryValue: "\(totalDatingMediaCount)",
                    secondaryLabel: "Photos",
                    tint: .pink
                )
                .listRowInsets(EdgeInsets(top: 8, leading: 0, bottom: 8, trailing: 0))
                .listRowBackground(Color.clear)
            }

            if viewModel.filteredDatingProfiles.isEmpty && viewModel.isLoading {
                ProgressView("Loading profiles...")
            } else if viewModel.filteredDatingProfiles.isEmpty {
                loopContentCard(tint: .pink) {
                    Label(
                        viewModel.datingProfiles.isEmpty
                            ? "No dating profiles found yet."
                            : "No profiles match your preferences yet.",
                        systemImage: "person.2.slash"
                    )
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.secondary)
                }
                .listRowInsets(EdgeInsets(top: 8, leading: 0, bottom: 8, trailing: 0))
                .listRowBackground(Color.clear)
            } else {
                ForEach(viewModel.filteredDatingProfiles) { profile in
                    datingProfileSpotlightCard(profile)
                    .listRowInsets(EdgeInsets(top: 8, leading: 0, bottom: 8, trailing: 0))
                    .listRowBackground(Color.clear)
                }
            }
        }
    }

    @ViewBuilder
    private var blindDateProfileSection: some View {
        Section("Blind Date Profile") {
            loopContentCard(tint: .purple) {
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: "sparkles")
                        .font(.headline.weight(.semibold))
                        .foregroundStyle(.purple)
                        .frame(width: 30, height: 30)
                        .background(Circle().fill(Color.purple.opacity(0.14)))
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Blind Date Studio")
                            .font(.subheadline.weight(.semibold))
                        Text("Set your profile, then move to Blind Date Screen to invite, accept, and track matches.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .listRowInsets(EdgeInsets(top: 8, leading: 0, bottom: 8, trailing: 0))
            .listRowBackground(Color.clear)
        }

        if viewModel.blindStatus == .matched {
            Section("Matched") {
                loopContentCard(tint: .purple) {
                    HStack(alignment: .top, spacing: 10) {
                        Image(systemName: "checkmark.seal.fill")
                            .font(.headline.weight(.bold))
                            .foregroundStyle(.green)
                            .frame(width: 30, height: 30)
                            .background(Circle().fill(Color.green.opacity(0.14)))
                        VStack(alignment: .leading, spacing: 5) {
                            Text("You have a match")
                                .font(.subheadline.weight(.semibold))
                            Text("You were moved to private chat and are no longer in the active loop.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }

                    if let chatId = viewModel.matchedChatId, !chatId.isEmpty {
                        NavigationLink("Open Private Chat") {
                            ConversationDetailView(user: user, conversationId: chatId)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(.purple)
                    } else {
                        NavigationLink("Open Social Inbox") {
                            ConversationsListView(user: user)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(.purple)
                    }

                    Divider()

                    Text("Rejoin Loop")
                        .font(.subheadline.weight(.semibold))

                    HStack {
                        Text("Required fee")
                            .foregroundStyle(.secondary)
                        Spacer()
                        Text(viewModel.blindDateEntryFeeDisplay)
                            .fontWeight(.semibold)
                    }

                    HStack {
                        Text("Payment method")
                            .foregroundStyle(.secondary)
                        Spacer()
                        Text(viewModel.blindDateRequiresPayment
                             ? (viewModel.isStaffExempt ? "Not needed" : viewModel.blindDateFundingLabel)
                             : "Not needed")
                    }

                    Button(viewModel.blindRejoinButtonTitle) {
                        showBlindRejoinConfirm = true
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.purple)
                    .disabled(viewModel.isLoading || !viewModel.canAffordBlindDateFee)

                    if !viewModel.canAffordBlindDateFee && viewModel.blindDateRequiresPayment {
                        Text("Add a saved card or verified mobile money method in Wallet > Payment Methods before rejoining.")
                            .font(.caption)
                            .foregroundStyle(.red)
                    }
                }
                .listRowInsets(EdgeInsets(top: 8, leading: 0, bottom: 8, trailing: 0))
                .listRowBackground(Color.clear)
            }
        } else if viewModel.blindStatus == .awaitingPayment {
            Section("Awaiting Approval") {
                loopContentCard(tint: .purple) {
                    Label("Approval still pending", systemImage: "clock.badge.exclamationmark")
                        .font(.subheadline.weight(.semibold))
                    Text("Your payment approval prompt has been sent. Approve it on your phone, then refresh this screen after confirmation.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .listRowInsets(EdgeInsets(top: 8, leading: 0, bottom: 8, trailing: 0))
                .listRowBackground(Color.clear)
            }
        } else if viewModel.canJoinBlindDate {
            Section("Blind Date Profile Details") {
                loopContentCard(tint: .purple) {
                    Text("Profile Details")
                        .font(.subheadline.weight(.semibold))

                    TextField("Bio", text: $viewModel.profileBio, axis: .vertical)
                        .lineLimit(2...5)
                        .textFieldStyle(.roundedBorder)

                    Picker("Gender", selection: $viewModel.profileGender) {
                        ForEach(DatingGender.allCases) { gender in
                            Text(gender.title).tag(gender)
                        }
                    }

                    Text("Build a small media collection so your Blind Date profile feels more intentional when people browse.")
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    PhotosPicker(
                        selection: $blindMediaItems,
                        maxSelectionCount: DateHubViewModel.blindDateMaxMediaCount,
                        matching: .any(of: [.images, .videos])
                    ) {
                        Label("Select photos or videos", systemImage: "photo.stack")
                    }
                    .buttonStyle(.bordered)

                    if !selectedBlindPreviewImages.isEmpty {
                        localImageCollectionShowcase(
                            title: "Profile photos",
                            subtitle: "\(selectedBlindPreviewImages.count) selected image\(selectedBlindPreviewImages.count == 1 ? "" : "s") ready for join",
                            images: selectedBlindPreviewImages,
                            tint: .purple
                        )
                    }

                    Divider()
                    Text("Complete your profile details first, then continue to review.")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                    Button("Continue to Payment") {
                        switch viewModel.gateBlindDateFlow() {
                        case .proceed:
                            showBlindProfileEditor = false
                            showBlindDatePaymentScreen = true
                        case .requireAge:
                            pendingDestination = .blindDate
                            showAgeDialog = true
                        case .requirePreferences:
                            showPreferenceDialog = true
                        case .accessDenied:
                            viewModel.errorMessage = viewModel.datingAccessDeniedMessage
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.purple)
                    .disabled(
                        viewModel.isLoading
                        || viewModel.profileBio.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                        || blindMediaDrafts.isEmpty
                    )
                }
                .listRowInsets(EdgeInsets(top: 8, leading: 0, bottom: 8, trailing: 0))
                .listRowBackground(Color.clear)
            }
        } else if viewModel.blindStatus == .active {
            Section("Blind Date Actions") {
                loopContentCard(tint: .purple) {
                    HStack {
                        Text("Status")
                            .font(.subheadline.weight(.semibold))
                        Spacer()
                        metaChip("Active in Loop", tint: .purple)
                    }

                    Text("Use Edit Profile below to update photos, videos, bio, and preferences.")
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    Button("Edit Blind Date Profile") {
                        showBlindProfileEditor = true
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.purple)

                    Button("Open Blind Date Screen") {
                        blindPagerTab = .browse
                        showBlindProfileEditor = false
                        showBlindDateScreen = true
                    }
                    .buttonStyle(.bordered)
                }
                .listRowInsets(EdgeInsets(top: 8, leading: 0, bottom: 8, trailing: 0))
                .listRowBackground(Color.clear)
            }
        }
    }

    @ViewBuilder
    private var blindDateDataSection: some View {
        if viewModel.blindStatus == .matched {
            Section("Blind Date Screen") {
                loopContentCard(tint: .purple) {
                    HStack(alignment: .top, spacing: 10) {
                        Image(systemName: "person.crop.circle.badge.plus")
                            .font(.headline.weight(.semibold))
                            .foregroundStyle(.purple)
                            .frame(width: 32, height: 32)
                            .background(Circle().fill(Color.purple.opacity(0.14)))
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Profile is now a separate screen")
                                .font(.subheadline.weight(.semibold))
                            Text("Use the top-right profile button to edit your Blind Date setup.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }

                    Button("Open Blind Date Profile") {
                        showBlindProfileEditor = true
                    }
                    .buttonStyle(.bordered)
                    .tint(.purple)
                }
                .listRowInsets(EdgeInsets(top: 8, leading: 0, bottom: 8, trailing: 0))
                .listRowBackground(Color.clear)

                loopContentCard(tint: .purple) {
                    Label("You are matched", systemImage: "checkmark.seal.fill")
                        .font(.subheadline.weight(.semibold))
                    Text("Matched users are moved to private chat. Rejoin from the profile button when ready.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    if let chatId = viewModel.matchedChatId, !chatId.isEmpty {
                        NavigationLink("Open Private Chat") {
                            ConversationDetailView(user: user, conversationId: chatId)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(.purple)
                    } else {
                        NavigationLink("Open Social Inbox") {
                            ConversationsListView(user: user)
                        }
                        .buttonStyle(.bordered)
                    }
                }
                .listRowInsets(EdgeInsets(top: 8, leading: 0, bottom: 8, trailing: 0))
                .listRowBackground(Color.clear)
            }
        } else if viewModel.blindStatus != .active {
            Section("Blind Date Screen") {
                loopContentCard(tint: .purple) {
                    HStack(alignment: .top, spacing: 10) {
                        Image(systemName: "person.crop.circle.badge.plus")
                            .font(.headline.weight(.semibold))
                            .foregroundStyle(.purple)
                            .frame(width: 32, height: 32)
                            .background(Circle().fill(Color.purple.opacity(0.14)))
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Profile is now a separate screen")
                                .font(.subheadline.weight(.semibold))
                            Text("Use the top-right profile button to complete your profile and payment flow.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }

                    Label("Join required", systemImage: "person.badge.plus")
                        .font(.subheadline.weight(.semibold))
                    Text("Complete Blind Date profile and payment first, then Browse, Invitations, and Timeline will appear here.")
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    Button("Open Blind Date Profile") {
                        showBlindProfileEditor = true
                    }
                    .buttonStyle(.bordered)
                    .tint(.purple)
                }
                .listRowInsets(EdgeInsets(top: 8, leading: 0, bottom: 8, trailing: 0))
                .listRowBackground(Color.clear)
            }
        } else {
            Section("Blind Date Screen") {
            loopContentCard(tint: .purple) {
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: "person.crop.circle.badge.plus")
                        .font(.headline.weight(.semibold))
                        .foregroundStyle(.purple)
                        .frame(width: 32, height: 32)
                        .background(Circle().fill(Color.purple.opacity(0.14)))
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Profile is now a separate screen")
                            .font(.subheadline.weight(.semibold))
                        Text("Use the top-right profile button anytime to update your Blind Date details.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                Button("Open Blind Date Profile") {
                    showBlindProfileEditor = true
                }
                .buttonStyle(.bordered)
                .tint(.purple)

                Divider()

                collectionDigestCard(
                    eyebrow: "Active collections",
                    title: "Browse owner collections in the loop",
                    subtitle: "Every active Blind Date profile shows as a compact personal gallery so invite decisions feel clearer and more human.",
                    primaryValue: "\(viewModel.filteredBlindProfiles.count)",
                    primaryLabel: "Visible",
                    secondaryValue: "\(filteredBlindMediaCount)",
                    secondaryLabel: "Moments",
                    tint: .purple
                )

                Divider()

                HStack {
                    Text("Sections")
                        .font(.subheadline.weight(.semibold))
                    Spacer()
                    metaChip(blindPagerTab.rawValue, tint: .purple)
                }

                HStack(spacing: 8) {
                    ForEach(BlindPagerTab.allCases) { tab in
                        Button(tab.rawValue) {
                            withAnimation(.easeInOut(duration: 0.2)) {
                                blindPagerTab = tab
                            }
                        }
                        .font(.caption.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                        .background(
                            Capsule()
                                .fill(blindPagerTab == tab ? Color.purple.opacity(0.2) : Color(.secondarySystemGroupedBackground))
                        )
                        .foregroundStyle(blindPagerTab == tab ? Color.purple : Color.secondary)
                        .buttonStyle(.plain)
                    }
                }

                switch blindPagerTab {
                case .browse:
                    TextField("Search by name", text: Binding(
                        get: { viewModel.blindSearchQuery },
                        set: { viewModel.updateBlindSearchQuery($0) }
                    ))
                    .textFieldStyle(.roundedBorder)
                    .autocorrectionDisabled()

                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(BlindGenderFilter.allCases) { filter in
                                Button(filter.rawValue) {
                                    withAnimation(.easeInOut(duration: 0.2)) {
                                        viewModel.updateBlindGenderFilter(filter)
                                    }
                                }
                                .font(.caption.weight(.semibold))
                                .padding(.horizontal, 12)
                                .padding(.vertical, 7)
                                .background(
                                    Capsule()
                                        .fill(viewModel.blindGenderFilter == filter ? Color.purple.opacity(0.2) : Color(.secondarySystemGroupedBackground))
                                )
                                .foregroundStyle(viewModel.blindGenderFilter == filter ? Color.purple : Color.secondary)
                                .buttonStyle(.plain)
                            }
                        }
                    }

                    if viewModel.filteredBlindProfiles.isEmpty {
                        Label("No active profiles match your filter.", systemImage: "line.3.horizontal.decrease.circle")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(viewModel.filteredBlindProfiles) { profile in
                            blindProfileSpotlightCard(profile)
                        }
                    }

                case .invitations:
                    if viewModel.receivedInvitations.isEmpty && viewModel.sentInvitations.isEmpty {
                        Label("No invitation activity yet.", systemImage: "envelope.badge")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.secondary)
                    } else {
                        if !viewModel.receivedInvitations.isEmpty {
                            Text("Incoming")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)
                            ForEach(viewModel.receivedInvitations) { invite in
                                invitationActivityCard(invite, isIncoming: true)
                            }
                        }

                        if !viewModel.sentInvitations.isEmpty {
                            Text("Outgoing")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)
                            ForEach(viewModel.sentInvitations) { invite in
                                invitationActivityCard(invite, isIncoming: false)
                            }
                        }
                    }

                case .timeline:
                    if viewModel.invitationTimeline.isEmpty {
                        Label("No timeline activity yet.", systemImage: "timeline.selection")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(viewModel.invitationTimeline) { item in
                            timelineActivityCard(item)
                        }
                    }
                }
            }
            .listRowInsets(EdgeInsets(top: 8, leading: 0, bottom: 8, trailing: 0))
            .listRowBackground(Color.clear)
        }
        }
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

    @ViewBuilder
    private func paymentInfoRow(
        label: String,
        value: String,
        emphasis: Bool = false
    ) -> some View {
        HStack(spacing: 8) {
            Text(label)
                .foregroundStyle(.secondary)
            Spacer()
            Text(value)
                .fontWeight(emphasis ? .semibold : .regular)
                .foregroundStyle(emphasis ? .primary : .secondary)
        }
        .font(.subheadline)
    }

    @ViewBuilder
    private func metaChip(_ label: String, tint: Color) -> some View {
        Text(label)
            .font(.caption2.weight(.semibold))
            .foregroundStyle(tint)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(
                Capsule()
                    .fill(tint.opacity(0.12))
            )
    }

    @ViewBuilder
    private func routeCard(
        title: String,
        subtitle: String,
        note: String,
        icon: String,
        accentLabel: String,
        tint: Color,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(alignment: .top, spacing: 14) {
                Image(systemName: icon)
                    .font(.headline.weight(.semibold))
                    .foregroundStyle(.white)
                    .frame(width: 42, height: 42)
                    .background(
                        LinearGradient(
                            colors: [tint.opacity(0.95), tint.opacity(0.65)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        in: RoundedRectangle(cornerRadius: 14, style: .continuous)
                    )

                VStack(alignment: .leading, spacing: 8) {
                    HStack(alignment: .top, spacing: 8) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(title)
                                .font(.headline.weight(.semibold))
                                .foregroundStyle(.primary)
                            Text(subtitle)
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                                .multilineTextAlignment(.leading)
                        }
                        Spacer(minLength: 0)
                        Image(systemName: "arrow.up.right")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(tint)
                    }

                    HStack(spacing: 8) {
                        Text(note)
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(tint)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(Capsule().fill(tint.opacity(0.12)))

                        Text(accentLabel)
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(Capsule().fill(Color(.tertiarySystemGroupedBackground)))
                    }
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(Color(.secondarySystemGroupedBackground))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .stroke(tint.opacity(0.15), lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private func metricTile(value: String, label: String, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(value)
                .font(.title3.weight(.bold))
                .foregroundStyle(.primary)
            Text(label)
                .font(.caption)
                .foregroundStyle(.secondary)
            RoundedRectangle(cornerRadius: 99, style: .continuous)
                .fill(tint.opacity(0.18))
                .frame(width: 42, height: 4)
        }
        .frame(maxWidth: .infinity, minHeight: 88, alignment: .leading)
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Color(.secondarySystemGroupedBackground))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(tint.opacity(0.12), lineWidth: 1)
        )
    }

    @ViewBuilder
    private func collectionDigestCard(
        eyebrow: String,
        title: String,
        subtitle: String,
        primaryValue: String,
        primaryLabel: String,
        secondaryValue: String,
        secondaryLabel: String,
        tint: Color
    ) -> some View {
        loopContentCard(tint: tint) {
            sectionHeader(
                eyebrow: eyebrow,
                title: title,
                subtitle: subtitle
            )

            HStack(spacing: 10) {
                collectionSnapshotTile(value: primaryValue, label: primaryLabel, tint: tint)
                collectionSnapshotTile(value: secondaryValue, label: secondaryLabel, tint: tint.opacity(0.82))
            }
        }
    }

    @ViewBuilder
    private func collectionSnapshotTile(value: String, label: String, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(value)
                .font(.title3.weight(.bold))
                .foregroundStyle(.primary)
            Text(label)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(tint.opacity(0.10))
        )
    }

    @ViewBuilder
    private func mediaCollectionShowcase(
        title: String,
        subtitle: String,
        urls: [String],
        tint: Color
    ) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            collectionCaption(title: title, subtitle: subtitle, tint: tint)
            profileMediaCarousel(urls: urls, tint: tint)
        }
    }

    @ViewBuilder
    private func localImageCollectionShowcase(
        title: String,
        subtitle: String,
        images: [UIImage],
        tint: Color
    ) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            collectionCaption(title: title, subtitle: subtitle, tint: tint)
            localImageCarousel(images: images, tint: tint)
        }
    }

    @ViewBuilder
    private func collectionCaption(title: String, subtitle: String, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(tint)
            Text(subtitle)
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
    }

    @ViewBuilder
    private func profileMediaCarousel(urls: [String], tint: Color) -> some View {
        let resolvedUrls = urls.compactMap(resolveDisplayURL)
        if !resolvedUrls.isEmpty {
            ZStack(alignment: .bottomLeading) {
                TabView {
                    ForEach(Array(resolvedUrls.enumerated()), id: \.offset) { _, url in
                        AsyncImage(url: url) { phase in
                            switch phase {
                            case .success(let image):
                                image
                                    .resizable()
                                    .scaledToFill()
                                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                                    .clipped()
                            case .failure:
                                mediaPlaceholder(tint: tint)
                            case .empty:
                                ZStack {
                                    mediaPlaceholder(tint: tint)
                                    ProgressView()
                                }
                            @unknown default:
                                mediaPlaceholder(tint: tint)
                            }
                        }
                        .frame(height: 248)
                        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                    }
                }
                .frame(height: 248)
                .tabViewStyle(.page(indexDisplayMode: resolvedUrls.count > 1 ? .automatic : .never))

                LinearGradient(
                    colors: [Color.clear, Color.black.opacity(0.25)],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                .allowsHitTesting(false)

                HStack {
                    Label(
                        "\(resolvedUrls.count) photo\(resolvedUrls.count == 1 ? "" : "s")",
                        systemImage: "photo.stack.fill"
                    )
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(.ultraThinMaterial, in: Capsule(style: .continuous))
                    .overlay(
                        Capsule(style: .continuous)
                            .stroke(Color.white.opacity(0.18), lineWidth: 1)
                    )

                    Spacer(minLength: 0)

                    Text("Collection")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.white.opacity(0.92))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(Color.black.opacity(0.20), in: Capsule(style: .continuous))
                }
                .padding(12)
            }
            .frame(height: 248)
        }
    }

    @ViewBuilder
    private func localImageCarousel(images: [UIImage], tint: Color) -> some View {
        if !images.isEmpty {
            ZStack(alignment: .bottomLeading) {
                TabView {
                    ForEach(Array(images.enumerated()), id: \.offset) { _, image in
                        Image(uiImage: image)
                            .resizable()
                            .scaledToFill()
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .clipped()
                            .frame(height: 248)
                            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                    }
                }
                .frame(height: 248)
                .tabViewStyle(.page(indexDisplayMode: images.count > 1 ? .automatic : .never))

                HStack {
                    Label(
                        "\(images.count) selected",
                        systemImage: "checkmark.circle.fill"
                    )
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(.ultraThinMaterial, in: Capsule(style: .continuous))

                    Spacer(minLength: 0)

                    Text("Draft collection")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.white.opacity(0.92))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(tint.opacity(0.75), in: Capsule(style: .continuous))
                }
                .padding(12)
            }
        }
    }

    @ViewBuilder
    private func mediaPlaceholder(tint: Color) -> some View {
        RoundedRectangle(cornerRadius: 16, style: .continuous)
            .fill(tint.opacity(0.12))
            .overlay(
                Image(systemName: "photo")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(tint.opacity(0.6))
            )
    }

    @ViewBuilder
    private func profileCollectionHeader(
        title: String,
        subtitle: String,
        name: String,
        tint: Color,
        badge: String?
    ) -> some View {
        HStack(alignment: .center, spacing: 12) {
            ZStack {
                Circle()
                    .fill(
                        LinearGradient(
                            colors: [tint.opacity(0.92), tint.opacity(0.58)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                Text(collectionInitials(for: name))
                    .font(.headline.weight(.bold))
                    .foregroundStyle(.white)
            }
            .frame(width: 42, height: 42)

            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.headline.weight(.semibold))
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer(minLength: 0)

            if let badge, !badge.isEmpty {
                metaChip(badge, tint: tint)
            }
        }
    }

    @ViewBuilder
    private func emptyCollectionPlaceholder(
        title: String,
        subtitle: String,
        tint: Color
    ) -> some View {
        VStack(spacing: 10) {
            Image(systemName: "photo.stack.fill")
                .font(.system(size: 32, weight: .semibold))
                .foregroundStyle(tint.opacity(0.72))
            Text(title)
                .font(.subheadline.weight(.semibold))
            Text(subtitle)
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .frame(height: 180)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(tint.opacity(0.08))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(tint.opacity(0.12), lineWidth: 1)
        )
    }

    private func collectionInitials(for name: String) -> String {
        let parts = name.split(separator: " ").prefix(2)
        let letters = parts.compactMap { $0.first.map(String.init) }.joined()
        if !letters.isEmpty { return letters.uppercased() }
        return String(name.prefix(2)).uppercased()
    }

    private func blindProfileCollectionMedia(_ profile: BlindDateProfileRecord) -> [String] {
        var media: [String] = []
        let avatar = profile.profilePictureUrl.trimmingCharacters(in: .whitespacesAndNewlines)
        if !avatar.isEmpty {
            media.append(avatar)
        }
        for raw in profile.media {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            if !media.contains(trimmed) {
                media.append(trimmed)
            }
        }
        return media
    }

    private func profileTimestampLabel(_ date: Date) -> String {
        if Calendar.current.isDateInToday(date) {
            return "Updated today"
        }
        return date.formatted(date: .abbreviated, time: .omitted)
    }

    private func resolveDisplayURL(_ raw: String) -> URL? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        if trimmed.lowercased().hasPrefix("http://") || trimmed.lowercased().hasPrefix("https://") {
            return URL(string: trimmed)
        }

        if trimmed.lowercased().hasPrefix("gs://") {
            let value = String(trimmed.dropFirst(5))
            let parts = value.split(separator: "/", maxSplits: 1, omittingEmptySubsequences: true)
            guard parts.count == 2 else { return nil }
            let bucket = String(parts[0])
            let objectPath = String(parts[1])
            let encoded = objectPath.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed)?
                .replacingOccurrences(of: "/", with: "%2F")
            guard let encoded else { return nil }
            return URL(string: "https://firebasestorage.googleapis.com/v0/b/\(bucket)/o/\(encoded)?alt=media")
        }

        return nil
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

    @ViewBuilder
    private func sectionHeader(
        eyebrow: String,
        title: String,
        subtitle: String
    ) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(eyebrow)
                .font(.caption2.weight(.semibold))
                .textCase(.uppercase)
                .tracking(0.8)
                .foregroundStyle(.secondary)
            Text(title)
                .font(.headline.weight(.semibold))
                .foregroundStyle(.primary)
            Text(subtitle)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    @ViewBuilder
    private func heroBadge(title: String, icon: String) -> some View {
        Label(title, systemImage: icon)
            .font(.caption.weight(.semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(
                Capsule()
                    .fill(.ultraThinMaterial)
                    .overlay(
                        Capsule()
                            .stroke(Color.white.opacity(0.14), lineWidth: 1)
                    )
            )
    }

    @ViewBuilder
    private func heroSnapshotTile(value: String, label: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.white)
            Text(label)
                .font(.caption2)
                .foregroundStyle(.white.opacity(0.76))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(Color.white.opacity(0.11), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    @ViewBuilder
    private func datingProfileSpotlightCard(_ profile: DatingProfileRecord) -> some View {
        let isMine = profile.uid == user.uid
        let accent = isMine ? Color.pink : Color.blue
        let profileName = profile.name.isEmpty ? "Unnamed profile" : profile.name
        let collectionTitle = isMine ? "Your collection" : "\(profileName)'s collection"
        let mediaCountText = profile.imageUrls.isEmpty
            ? "No photos yet"
            : "\(profile.imageUrls.count) photo\(profile.imageUrls.count == 1 ? "" : "s")"
        let collectionSubtitle = [
            mediaCountText,
            profile.createdAt.map(profileTimestampLabel)
        ]
        .compactMap { $0 }
        .joined(separator: " • ")
        loopContentCard(tint: accent) {
            profileCollectionHeader(
                title: collectionTitle,
                subtitle: collectionSubtitle.isEmpty ? "A personal dating gallery" : collectionSubtitle,
                name: profileName,
                tint: accent,
                badge: isMine ? "You" : nil
            )

            if !profile.imageUrls.isEmpty {
                profileMediaCarousel(urls: profile.imageUrls, tint: accent)
            } else {
                emptyCollectionPlaceholder(
                    title: "No photos yet",
                    subtitle: "Add a few images so this profile feels more complete.",
                    tint: accent
                )
            }

            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 8) {
                    Text(profile.bio.isEmpty ? "No bio yet." : profile.bio)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)

                    HStack(spacing: 8) {
                        metaChip(profile.gender.capitalized, tint: .pink)
                        metaChip("Looking for \(profile.lookingFor.capitalized)", tint: .indigo)
                        if !profile.country.isEmpty {
                            metaChip(profile.country, tint: .orange)
                        }
                    }
                }
                Spacer(minLength: 0)
            }

            if isMine {
                Text("This is your active dating profile. Edit it anytime from the profile action above.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                DatingLoopInviteActionButton(
                    inviteState: viewModel.datingInviteState(for: profile.uid),
                    isSending: viewModel.isSendingDatingInvitation(to: profile.uid),
                    action: {
                        Task { await viewModel.sendDatingChatInvitation(to: profile.uid) }
                    }
                )
            }
        }
    }

    @ViewBuilder
    private func blindProfileSpotlightCard(_ profile: BlindDateProfileRecord) -> some View {
        let media = blindProfileCollectionMedia(profile)
        let profileName = profile.name.isEmpty ? "Unknown user" : profile.name
        let mediaCountText = media.isEmpty
            ? "No moments yet"
            : "\(media.count) moment\(media.count == 1 ? "" : "s")"
        let collectionSubtitle = [
            mediaCountText,
            profile.postedAt.map(profileTimestampLabel)
        ]
        .compactMap { $0 }
        .joined(separator: " • ")
        loopContentCard(tint: .purple) {
            profileCollectionHeader(
                title: "\(profileName)'s collection",
                subtitle: collectionSubtitle.isEmpty ? "A private-intent gallery" : collectionSubtitle,
                name: profileName,
                tint: .purple,
                badge: profile.status.capitalized
            )

            if !media.isEmpty {
                profileMediaCarousel(urls: media, tint: .purple)
            } else {
                emptyCollectionPlaceholder(
                    title: "Media coming soon",
                    subtitle: "This profile has not added gallery moments yet.",
                    tint: .purple
                )
            }

            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 8) {
                    Text(profile.bio.isEmpty ? "No bio provided." : profile.bio)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    HStack(spacing: 8) {
                        metaChip(profile.gender.capitalized, tint: .purple)
                        metaChip(profile.status.capitalized, tint: .indigo)
                    }
                }
                Spacer(minLength: 0)
            }

            BlindDateInviteActionButton(
                inviteState: viewModel.blindInviteState(for: profile.userId),
                isSending: viewModel.isSendingBlindInvitation(to: profile.userId),
                canSend: viewModel.canSendBlindInvitation(to: profile.userId),
                action: {
                    Task { await viewModel.sendBlindInvitation(to: profile.userId) }
                }
            )
        }
    }

    @ViewBuilder
    private func invitationActivityCard(
        _ invite: BlindDateInvitationRecord,
        isIncoming: Bool
    ) -> some View {
        let accent = isIncoming ? Color.indigo : Color.teal
        loopContentCard(tint: accent) {
            HStack(alignment: .top, spacing: 12) {
                Circle()
                    .fill(accent.opacity(0.16))
                    .frame(width: 42, height: 42)
                    .overlay(
                        Image(systemName: isIncoming ? "arrow.down.left.circle.fill" : "arrow.up.right.circle.fill")
                            .foregroundStyle(accent)
                    )

                VStack(alignment: .leading, spacing: 8) {
                    Text(
                        isIncoming
                        ? (invite.senderName.isEmpty ? "Unknown sender" : invite.senderName)
                        : (invite.recipientName.isEmpty ? "Unknown recipient" : invite.recipientName)
                    )
                    .font(.headline)

                    Text(isIncoming ? "Incoming invitation waiting for your response." : "Outgoing invitation sent from your profile.")
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    metaChip(invite.status.capitalized, tint: accent)
                }
                Spacer(minLength: 0)
            }

            if isIncoming {
                HStack {
                    Button("Accept") {
                        Task { await viewModel.acceptBlindInvitation(invite) }
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.green)

                    Button("Decline", role: .destructive) {
                        Task { await viewModel.declineBlindInvitation(invite) }
                    }
                    .buttonStyle(.bordered)
                }
            }
        }
    }

    @ViewBuilder
    private func timelineActivityCard(_ item: BlindDateTimelineItemRecord) -> some View {
        loopContentCard(tint: .orange) {
            HStack(alignment: .top, spacing: 12) {
                Circle()
                    .fill(Color.orange.opacity(0.15))
                    .frame(width: 42, height: 42)
                    .overlay(
                        Image(systemName: item.direction == .received ? "tray.and.arrow.down.fill" : "paperplane.fill")
                            .foregroundStyle(.orange)
                    )

                VStack(alignment: .leading, spacing: 8) {
                    Text(item.otherUserName)
                        .font(.headline)
                    metaChip("\(item.direction.rawValue.capitalized) • \(item.status.capitalized)", tint: .orange)
                    if let updatedAt = item.updatedAt {
                        Text(updatedAt, style: .relative)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 0)
            }
        }
    }

    private func blindStatusTitle(_ status: BlindDateUserStatusRecord) -> String {
        switch status {
        case .notJoined:
            return "Not Joined"
        case .active:
            return "Active"
        case .matched:
            return "Matched"
        case .awaitingPayment:
            return "Awaiting Payment"
        case .expired:
            return "Expired"
        }
    }

    private func loadPhotoData(from items: [PhotosPickerItem]) async -> [Data] {
        var loaded: [Data] = []
        for item in items {
            if let data = try? await item.loadTransferable(type: Data.self) {
                loaded.append(data)
            }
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
