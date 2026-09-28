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
    @StateObject private var viewModel: DateHubViewModel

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

    init(user: AppSessionUser) {
        self.user = user
        _viewModel = StateObject(wrappedValue: DateHubViewModel(user: user))
    }

    var body: some View {
        withSharedAlerts(
            ScrollView {
                VStack(spacing: 18) {
                    dashboardHeroCard
                    loopRoutesCard
                    metricsCard

                    if let status = viewModel.statusMessage, !status.isEmpty {
                        statusBanner(status)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 12)
                .padding(.bottom, 24)
            }
            .background(
                LinearGradient(
                    colors: [
                        Color(.systemGroupedBackground),
                        Color(.secondarySystemGroupedBackground).opacity(0.42)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .ignoresSafeArea()
            )
            .navigationTitle("Date Hub")
            .navigationBarTitleDisplayMode(.inline)
            .task {
                await viewModel.refresh()
                handlePendingDeepLinkIfNeeded()
            }
            .refreshable { await viewModel.refresh() }
            .onReceive(deepLinkManager.$pendingRequest) { _ in
                handlePendingDeepLinkIfNeeded()
            }
            .onChange(of: datingPhotoItems) { _, items in
                Task { datingPhotoData = await loadPhotoData(from: items) }
            }
            .onChange(of: blindMediaItems) { _, items in
                Task { blindMediaDrafts = await loadMediaUploads(from: items) }
            }
            .navigationDestination(isPresented: $showDatingLoopScreen) {
                withSharedAlerts(
                    List {
                        Section {
                            destinationHeroCard(
                                title: "Dating Loop",
                                subtitle: "Discover people in your community. Use the top-right profile button to create or update your profile.",
                                icon: "heart.circle.fill",
                                tint: .pink
                            )
                        }

                        if let status = viewModel.statusMessage, !status.isEmpty {
                            Section {
                                Text(status)
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                            }
                        }

                        datingDataSection
                    }
                    .navigationTitle("Dating Loop")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItemGroup(placement: .topBarTrailing) {
                            Button {
                                showDatingProfileEditor = true
                            } label: {
                                Image(systemName: "person.crop.circle")
                            }
                            .accessibilityLabel("Open Dating Profile")

                            NavigationLink {
                                AIAssistantView()
                            } label: {
                                Image(systemName: "sparkles")
                            }
                            .accessibilityLabel("Open Dating Loop AI")
                        }
                    }
                    .navigationDestination(isPresented: $showDatingProfileEditor) {
                        withSharedAlerts(
                            List {
                                Section {
                                    destinationHeroCard(
                                        title: "Dating Profile",
                                        subtitle: "Create or update your profile details and photos.",
                                        icon: "person.crop.circle.fill",
                                        tint: .pink
                                    )
                                }
                                datingProfileSection
                            }
                            .navigationTitle("Dating Profile")
                            .navigationBarTitleDisplayMode(.inline)
                        )
                    }
                )
            }
            .navigationDestination(isPresented: $showBlindDateScreen) {
                withSharedAlerts(
                    List {
                        Section {
                            destinationHeroCard(
                                title: "Blind Date",
                                subtitle: "Browse, invite, and match. Use the top-right profile button to set up or update your profile.",
                                icon: "person.2.circle.fill",
                                tint: .purple
                            )
                        }

                        if let status = viewModel.statusMessage, !status.isEmpty {
                            Section {
                                Text(status)
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                            }
                        }

                        blindDateDataSection
                    }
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
                                AIAssistantView()
                            } label: {
                                Image(systemName: "sparkles")
                            }
                            .accessibilityLabel("Open Blind Date AI")
                        }
                    }
                    .navigationDestination(isPresented: $showBlindProfileEditor) {
                        withSharedAlerts(
                            List {
                                Section {
                                    destinationHeroCard(
                                        title: "Blind Date Profile",
                                        subtitle: "Set your details first, then continue to payment when required.",
                                        icon: "person.crop.square.fill",
                                        tint: .purple
                                    )
                                }
                                blindDateProfileSection
                            }
                            .navigationTitle("Blind Date Profile")
                            .navigationBarTitleDisplayMode(.inline)
                        )
                    }
                )
            }
            .navigationDestination(isPresented: $showBlindDatePaymentScreen) {
                withSharedAlerts(
                    List {
                        Section {
                            destinationHeroCard(
                                title: "Blind Date Payment",
                                subtitle: "Step 2 of 2: review payment and confirm to activate your Blind Date profile.",
                                icon: "creditcard.fill",
                                tint: .purple
                            )
                        }

                        Section("Entry Fee Payment") {
                            loopContentCard(tint: .purple) {
                                Label("Payment Summary", systemImage: "list.bullet.rectangle.portrait")
                                    .font(.subheadline.weight(.semibold))

                                paymentInfoRow(
                                    label: "Required fee",
                                    value: viewModel.isStaffExempt ? "Staff Exempt" : viewModel.blindDateFeeLabel,
                                    emphasis: true
                                )
                                paymentInfoRow(label: "Wallet balance", value: viewModel.walletBalanceLabel)
                                if !viewModel.isStaffExempt && viewModel.hasBlindPaymentPreview {
                                    paymentInfoRow(label: "Balance after join", value: viewModel.postJoinBalanceLabel)
                                }

                                Divider()

                                HStack(spacing: 8) {
                                    Image(systemName: (viewModel.canAffordBlindDateFee || viewModel.isStaffExempt) ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                                        .foregroundStyle((viewModel.canAffordBlindDateFee || viewModel.isStaffExempt) ? .green : .orange)
                                    Text(
                                        (viewModel.canAffordBlindDateFee || viewModel.isStaffExempt)
                                        ? "Ready to continue"
                                        : "Not enough wallet balance yet"
                                    )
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
                                    : "When you tap Pay & Join, the backend debits the fee first, then activates your Blind Date profile."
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
                                    || viewModel.blindBio.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                                    || blindMediaDrafts.isEmpty
                                    || !viewModel.canAffordBlindDateFee
                                )

                                if !viewModel.canAffordBlindDateFee && !viewModel.isStaffExempt {
                                    Text("Insufficient wallet balance for Blind Date entry fee.")
                                        .font(.caption)
                                        .foregroundStyle(.red)
                                }
                            }
                            .listRowInsets(EdgeInsets(top: 8, leading: 0, bottom: 8, trailing: 0))
                            .listRowBackground(Color.clear)
                        }
                    }
                    .navigationTitle("Blind Date Payment")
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
                                AIAssistantView()
                            } label: {
                                Image(systemName: "sparkles")
                            }
                            .accessibilityLabel("Open AI Assistant")
                        }
                    }
                )
            }
        )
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

                    if age < 18 {
                        pendingDestination = nil
                        viewModel.statusMessage = "You must be 18+ to access this section."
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
                    showDatingLoopScreen = true
                }
                Button("Cancel", role: .cancel) {
                    pendingDestination = nil
                }
            } message: {
                Text("Blind Date requires an active dating profile with your preferences.")
            }
            .alert("Confirm Blind Date Join", isPresented: $showBlindJoinConfirm) {
                Button(viewModel.isStaffExempt ? "Confirm & Join" : "Confirm \(viewModel.blindDateFeeLabel) Payment") {
                    Task {
                        await viewModel.joinBlindDate(newMediaData: blindMediaDrafts)
                        if viewModel.errorMessage == nil {
                            blindMediaDrafts = []
                            blindMediaItems = []
                            showBlindDatePaymentScreen = false
                            showBlindProfileEditor = false
                        }
                    }
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text(
                    viewModel.isStaffExempt
                    ? "Staff exemption detected. No fee will be charged."
                    : "This join will debit \(viewModel.blindDateFeeLabel) from your wallet (\(viewModel.walletBalanceLabel)) before activating your Blind Date profile."
                )
            }
            .alert("Confirm Rejoin", isPresented: $showBlindRejoinConfirm) {
                Button(viewModel.isStaffExempt ? "Confirm Rejoin" : "Confirm \(viewModel.blindDateFeeLabel) Payment") {
                    Task { await viewModel.rejoinBlindDate() }
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text(
                    viewModel.isStaffExempt
                    ? "Staff exemption detected. Rejoin will not charge a fee."
                    : "Rejoining the loop will debit \(viewModel.blindDateFeeLabel) from your wallet before your profile becomes active again."
                )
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

    @ViewBuilder
    private var dashboardHeroCard: some View {
        ZStack(alignment: .topTrailing) {
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [
                            Color(red: 0.28, green: 0.16, blue: 0.56),
                            Color(red: 0.79, green: 0.22, blue: 0.55),
                            Color(red: 0.96, green: 0.47, blue: 0.44)
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 24, style: .continuous)
                        .stroke(Color.white.opacity(0.22), lineWidth: 1)
                )

            VStack(alignment: .leading, spacing: 12) {
                Text("Community Connections")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.white.opacity(0.9))
                Text("Date Hub")
                    .font(.title2.weight(.bold))
                    .foregroundStyle(.white)
                Text("Choose your loop and move through a guided flow with age and profile checks.")
                    .font(.subheadline)
                    .foregroundStyle(.white.opacity(0.9))
            }
            .padding(18)

            if viewModel.isStaffExempt {
                Label("Staff Exempt", systemImage: "checkmark.shield.fill")
                    .font(.caption2.weight(.semibold))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(.ultraThinMaterial, in: Capsule())
                    .foregroundStyle(.white)
                    .padding(12)
            }
        }
        .shadow(color: Color.black.opacity(0.12), radius: 14, x: 0, y: 8)
    }

    @ViewBuilder
    private var loopRoutesCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Choose a Loop")
                .font(.headline.weight(.semibold))

            HStack(spacing: 10) {
                routeCard(
                    title: "Dating Loop",
                    subtitle: "Profile and discovery",
                    note: "Age check required",
                    icon: "heart.circle.fill",
                    tint: .pink
                ) {
                    openDestination(.datingLoop)
                }

                routeCard(
                    title: "Blind Date",
                    subtitle: "Invite and match",
                    note: "Age + profile required",
                    icon: "person.2.circle.fill",
                    tint: .purple
                ) {
                    openDestination(.blindDate)
                }
            }
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(Color(.systemBackground))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .stroke(Color.black.opacity(0.06), lineWidth: 1)
        )
    }

    @ViewBuilder
    private var metricsCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Live Metrics")
                .font(.headline.weight(.semibold))

            HStack(spacing: 8) {
                metricTile(value: "\(viewModel.datingProfiles.count)", label: "Dating")
                metricTile(value: "\(viewModel.blindProfiles.count)", label: "Blind")
                metricTile(value: "\(viewModel.receivedInvitations.count)", label: "Pending")
                metricTile(value: "\(viewModel.invitationTimeline.count)", label: "Timeline")
            }
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(Color(.systemBackground))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .stroke(Color.black.opacity(0.06), lineWidth: 1)
        )
    }

    @ViewBuilder
    private func statusBanner(_ message: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "info.circle.fill")
                .foregroundStyle(.blue)
            Text(message)
                .font(.footnote)
                .foregroundStyle(.secondary)
            Spacer(minLength: 0)
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Color(.systemBackground))
        )
    }

    private func openDestination(_ destination: DateDestination) {
        switch destination {
        case .datingLoop:
            guard viewModel.hasVerifiedAge else {
                pendingDestination = .datingLoop
                showAgeDialog = true
                return
            }
            showBlindDatePaymentScreen = false
            showDatingLoopScreen = true
        case .blindDate:
            switch viewModel.gateBlindDateFlow() {
            case .proceed:
                showBlindDatePaymentScreen = false
                showBlindDateScreen = true
            case .requireAge:
                pendingDestination = .blindDate
                showAgeDialog = true
            case .requirePreferences:
                showPreferenceDialog = true
            }
        }
    }

    private func handlePendingDeepLinkIfNeeded() {
        guard let request = deepLinkManager.pendingRequest else { return }
        switch request.destination {
        case .blindDate:
            openBlindDateFromDeepLink()
            deepLinkManager.consume(requestId: request.id)
        }
    }

    private func openBlindDateFromDeepLink() {
        switch viewModel.gateBlindDateFlow() {
        case .proceed:
            showBlindDatePaymentScreen = false
            showBlindDateScreen = true
        case .requireAge:
            pendingDestination = .blindDate
            showAgeDialog = true
        case .requirePreferences:
            showPreferenceDialog = true
        }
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
        .padding(.vertical, 4)
    }

    @ViewBuilder
    private var datingProfileSection: some View {
        Section("Dating Profile") {
            loopContentCard(tint: .pink) {
                Text("Profile Basics")
                    .font(.subheadline.weight(.semibold))
                TextField("Name", text: $viewModel.profileName)
                    .textFieldStyle(.roundedBorder)
                TextField("Bio", text: $viewModel.profileBio, axis: .vertical)
                    .lineLimit(2...5)
                    .textFieldStyle(.roundedBorder)
                TextField("Phone", text: $viewModel.profilePhone)
                    .keyboardType(.phonePad)
                    .textFieldStyle(.roundedBorder)
                CountrySelectionField(
                    title: "Country",
                    selection: $viewModel.profileCountry,
                    options: CountryDirectory.globalCountries,
                    searchPrompt: "Search all countries"
                )
            }
            .listRowInsets(EdgeInsets(top: 8, leading: 0, bottom: 8, trailing: 0))
            .listRowBackground(Color.clear)

            loopContentCard(tint: .indigo) {
                Text("Preferences")
                    .font(.subheadline.weight(.semibold))
                Picker("Gender", selection: $viewModel.profileGender) {
                    ForEach(DatingGender.allCases) { gender in
                        Text(gender.title).tag(gender)
                    }
                }
                Picker("Looking For", selection: $viewModel.profileLookingFor) {
                    ForEach(DatingLookingFor.allCases) { lookingFor in
                        Text(lookingFor.title).tag(lookingFor)
                    }
                }
            }
            .listRowInsets(EdgeInsets(top: 8, leading: 0, bottom: 8, trailing: 0))
            .listRowBackground(Color.clear)

            loopContentCard(tint: .orange) {
                Text("Profile Media")
                    .font(.subheadline.weight(.semibold))
                PhotosPicker(
                    selection: $datingPhotoItems,
                    maxSelectionCount: 6,
                    matching: .images
                ) {
                    Label("Select profile photos", systemImage: "photo.on.rectangle")
                }
                .buttonStyle(.bordered)

                if !datingPhotoData.isEmpty {
                    Text("Selected new photos: \(datingPhotoData.count)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                if !viewModel.existingDatingImageUrls.isEmpty {
                    Text("Existing photos: \(viewModel.existingDatingImageUrls.count)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    profileMediaCarousel(
                        urls: viewModel.existingDatingImageUrls,
                        tint: .orange
                    )
                }
            }
            .listRowInsets(EdgeInsets(top: 8, leading: 0, bottom: 8, trailing: 0))
            .listRowBackground(Color.clear)

            loopContentCard(tint: .pink) {
                Button(viewModel.isLoading ? "Saving..." : (viewModel.hasDatingProfile ? "Update Dating Profile" : "Create Dating Profile")) {
                    guard viewModel.hasVerifiedAge else {
                        pendingDestination = nil
                        showAgeDialog = true
                        return
                    }
                    Task {
                        await viewModel.saveDatingProfile(newImageData: datingPhotoData)
                        if viewModel.errorMessage == nil {
                            datingPhotoData = []
                            datingPhotoItems = []
                            showDatingProfileEditor = false
                        }
                    }
                }
                .buttonStyle(.borderedProminent)
                .tint(.pink)

                if viewModel.hasDatingProfile {
                    Button("Delete Dating Profile", role: .destructive) {
                        showDeleteDatingProfileConfirm = true
                    }
                    .buttonStyle(.bordered)
                    .disabled(viewModel.isLoading)
                }
            }
            .listRowInsets(EdgeInsets(top: 8, leading: 0, bottom: 8, trailing: 0))
            .listRowBackground(Color.clear)
        }
    }

    @ViewBuilder
    private var datingDataSection: some View {
        Section("Date Screen") {
            loopContentCard(tint: .pink) {
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: "person.crop.circle.badge.plus")
                        .font(.headline.weight(.semibold))
                        .foregroundStyle(.pink)
                        .frame(width: 32, height: 32)
                        .background(Circle().fill(Color.pink.opacity(0.14)))
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Profile is now a separate screen")
                            .font(.subheadline.weight(.semibold))
                        Text("Use the top-right profile button to create or update your Dating Loop profile.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                Button("Open Dating Profile") {
                    showDatingProfileEditor = true
                }
                .buttonStyle(.bordered)
                .tint(.pink)
            }
            .listRowInsets(EdgeInsets(top: 8, leading: 0, bottom: 8, trailing: 0))
            .listRowBackground(Color.clear)

            if viewModel.datingProfiles.isEmpty && viewModel.isLoading {
                ProgressView("Loading profiles...")
            } else if viewModel.datingProfiles.isEmpty {
                loopContentCard(tint: .pink) {
                    Label("No dating profiles found yet.", systemImage: "person.2.slash")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.secondary)
                }
                .listRowInsets(EdgeInsets(top: 8, leading: 0, bottom: 8, trailing: 0))
                .listRowBackground(Color.clear)
            } else {
                ForEach(viewModel.datingProfiles) { profile in
                    loopContentCard(tint: profile.uid == user.uid ? .pink : .blue) {
                        profileMediaCarousel(
                            urls: profile.imageUrls,
                            tint: profile.uid == user.uid ? .pink : .blue
                        )
                        HStack(alignment: .top, spacing: 10) {
                            VStack(alignment: .leading, spacing: 6) {
                                Text(profile.name.isEmpty ? "Unnamed profile" : profile.name)
                                    .font(.headline)
                                Text(profile.bio.isEmpty ? "No bio yet." : profile.bio)
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)

                                HStack(spacing: 8) {
                                    metaChip(profile.gender.capitalized, tint: .pink)
                                    metaChip("Looking for \(profile.lookingFor.capitalized)", tint: .indigo)
                                }
                            }
                            Spacer(minLength: 0)
                        }

                        if profile.uid != user.uid {
                            Button("Send Chat Invitation") {
                                Task { await viewModel.sendDatingChatInvitation(to: profile.uid) }
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(.pink)
                        } else {
                            Text("This is your active dating profile.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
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
                        Text(viewModel.isStaffExempt ? "Staff Exempt" : viewModel.blindDateFeeLabel)
                            .fontWeight(.semibold)
                    }

                    HStack {
                        Text("Wallet balance")
                            .foregroundStyle(.secondary)
                        Spacer()
                        Text(viewModel.walletBalanceLabel)
                    }

                    if !viewModel.isStaffExempt && viewModel.hasBlindPaymentPreview {
                        HStack {
                            Text("Balance after rejoin")
                                .foregroundStyle(.secondary)
                            Spacer()
                            Text(viewModel.postJoinBalanceLabel)
                        }
                    }

                    Button(viewModel.isLoading ? "Rejoining..." : (viewModel.isStaffExempt ? "Rejoin Loop (No Fee)" : "Pay \(viewModel.blindDateFeeLabel) and Rejoin")) {
                        showBlindRejoinConfirm = true
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.purple)
                    .disabled(viewModel.isLoading || !viewModel.canAffordBlindDateFee)

                    if !viewModel.canAffordBlindDateFee && !viewModel.isStaffExempt {
                        Text("Insufficient wallet balance for rejoin fee.")
                            .font(.caption)
                            .foregroundStyle(.red)
                    }
                }
                .listRowInsets(EdgeInsets(top: 8, leading: 0, bottom: 8, trailing: 0))
                .listRowBackground(Color.clear)
            }
        } else if viewModel.canJoinBlindDate {
            Section("Blind Date Profile Details") {
                loopContentCard(tint: .purple) {
                    Text("Profile Details")
                        .font(.subheadline.weight(.semibold))

                    TextField("Blind Date Bio", text: $viewModel.blindBio, axis: .vertical)
                        .lineLimit(2...5)
                        .textFieldStyle(.roundedBorder)

                    Picker("Gender", selection: $viewModel.blindGender) {
                        ForEach(DatingGender.allCases) { gender in
                            Text(gender.title).tag(gender)
                        }
                    }

                    PhotosPicker(
                        selection: $blindMediaItems,
                        maxSelectionCount: 4,
                        matching: .images
                    ) {
                        Label("Select blind date media", systemImage: "photo.stack")
                    }
                    .buttonStyle(.bordered)

                    if !blindMediaDrafts.isEmpty {
                        let imageCount = blindMediaDrafts.count
                        Text("Selected: \(imageCount) image\(imageCount == 1 ? "" : "s")")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }

                    Divider()
                    Text("Complete your profile details first, then continue to the payment screen.")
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
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.purple)
                    .disabled(
                        viewModel.isLoading
                        || viewModel.blindBio.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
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

                    Text("Browse, invitations, and timeline are available in Blind Date Screen.")
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    Button("Open Blind Date Screen") {
                        blindPagerTab = .browse
                        showBlindProfileEditor = false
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

                    HStack(spacing: 8) {
                        ForEach(BlindGenderFilter.allCases) { filter in
                            Button(filter.rawValue) {
                                withAnimation(.easeInOut(duration: 0.2)) {
                                    viewModel.updateBlindGenderFilter(filter)
                                }
                            }
                            .font(.caption.weight(.semibold))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(
                                Capsule()
                                    .fill(viewModel.blindGenderFilter == filter ? Color.purple.opacity(0.2) : Color(.secondarySystemGroupedBackground))
                            )
                            .foregroundStyle(viewModel.blindGenderFilter == filter ? Color.purple : Color.secondary)
                            .buttonStyle(.plain)
                        }
                    }

                    if viewModel.filteredBlindProfiles.isEmpty {
                        Label("No active profiles match your filter.", systemImage: "line.3.horizontal.decrease.circle")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(viewModel.filteredBlindProfiles) { profile in
                            VStack(alignment: .leading, spacing: 8) {
                                profileMediaCarousel(
                                    urls: profile.media,
                                    tint: .purple
                                )
                                Text(profile.name.isEmpty ? "Unknown user" : profile.name)
                                    .font(.headline)
                                Text(profile.bio.isEmpty ? "No bio provided." : profile.bio)
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                                metaChip(profile.gender.capitalized, tint: .purple)

                                Button("Send Blind Date Invitation") {
                                    Task { await viewModel.sendBlindInvitation(to: profile.userId) }
                                }
                                .buttonStyle(.borderedProminent)
                                .tint(.purple)
                            }
                            .padding(12)
                            .background(
                                RoundedRectangle(cornerRadius: 14, style: .continuous)
                                    .fill(Color(.tertiarySystemGroupedBackground))
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 14, style: .continuous)
                                    .stroke(Color.purple.opacity(0.12), lineWidth: 1)
                            )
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
                                VStack(alignment: .leading, spacing: 8) {
                                    Text(invite.senderName.isEmpty ? "Unknown sender" : invite.senderName)
                                        .font(.headline)
                                    metaChip(invite.status.capitalized, tint: .indigo)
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
                                .padding(12)
                                .background(
                                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                                        .fill(Color(.tertiarySystemGroupedBackground))
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                                        .stroke(Color.indigo.opacity(0.12), lineWidth: 1)
                                )
                            }
                        }

                        if !viewModel.sentInvitations.isEmpty {
                            Text("Outgoing")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)
                            ForEach(viewModel.sentInvitations) { invite in
                                VStack(alignment: .leading, spacing: 6) {
                                    Text(invite.recipientName.isEmpty ? "Unknown recipient" : invite.recipientName)
                                        .font(.headline)
                                    metaChip(invite.status.capitalized, tint: .teal)
                                }
                                .padding(12)
                                .background(
                                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                                        .fill(Color(.tertiarySystemGroupedBackground))
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                                        .stroke(Color.teal.opacity(0.12), lineWidth: 1)
                                )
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
                            VStack(alignment: .leading, spacing: 6) {
                                Text(item.otherUserName)
                                    .font(.headline)
                                metaChip("\(item.direction.rawValue.capitalized) - \(item.status.capitalized)", tint: .orange)
                                if let updatedAt = item.updatedAt {
                                    Text(updatedAt, style: .relative)
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }
                            }
                            .padding(12)
                            .background(
                                RoundedRectangle(cornerRadius: 14, style: .continuous)
                                    .fill(Color(.tertiarySystemGroupedBackground))
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 14, style: .continuous)
                                    .stroke(Color.orange.opacity(0.12), lineWidth: 1)
                            )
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
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(Color(.secondarySystemGroupedBackground))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(tint.opacity(0.2), lineWidth: 1)
        )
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
        tint: Color,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 8) {
                Image(systemName: icon)
                    .font(.headline.weight(.semibold))
                    .foregroundStyle(tint)
                    .frame(width: 30, height: 30)
                    .background(Circle().fill(tint.opacity(0.16)))
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.leading)
                Text(note)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(tint)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(
                        Capsule()
                            .fill(tint.opacity(0.12))
                    )
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(Color(.secondarySystemGroupedBackground))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .stroke(tint.opacity(0.18), lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private func metricTile(value: String, label: String) -> some View {
        VStack(spacing: 2) {
            Text(value)
                .font(.subheadline.weight(.bold))
                .foregroundStyle(.primary)
            Text(label)
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 10)
                .fill(Color(.secondarySystemGroupedBackground))
        )
    }

    @ViewBuilder
    private func profileMediaCarousel(urls: [String], tint: Color) -> some View {
        let resolvedUrls = urls.compactMap(resolveDisplayURL)
        if !resolvedUrls.isEmpty {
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
                    .frame(height: 220)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
            }
            .frame(height: 220)
            .tabViewStyle(.page(indexDisplayMode: resolvedUrls.count > 1 ? .automatic : .never))
        }
    }

    @ViewBuilder
    private func mediaPlaceholder(tint: Color) -> some View {
        RoundedRectangle(cornerRadius: 12, style: .continuous)
            .fill(tint.opacity(0.12))
            .overlay(
                Image(systemName: "photo")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(tint.opacity(0.6))
            )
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
        3. Open Date Hub.
        4. Tap Blind Date.
        """
    }

    private func blindStatusTitle(_ status: BlindDateUserStatusRecord) -> String {
        switch status {
        case .notJoined:
            return "Not Joined"
        case .active:
            return "Active"
        case .matched:
            return "Matched"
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
            if let image = UIImage(data: data), let jpeg = image.jpegData(compressionQuality: 0.88) {
                uploads.append(DateMediaUpload(data: jpeg, fileExtension: "jpg", contentType: "image/jpeg"))
            } else {
                uploads.append(DateMediaUpload(data: data, fileExtension: "jpg", contentType: "image/jpeg"))
            }
        }
        return uploads
    }
}
