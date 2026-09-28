import SwiftUI

private enum WalletRecipientLane: String, CaseIterable, Identifiable {
    case appUser = "app_user"
    case mobileMoney = "mobile_money"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .appUser: return "App User"
        case .mobileMoney: return "Mobile Money"
        }
    }

    var subtitle: String {
        switch self {
        case .appUser: return "Send to another app user wallet/card/bank route"
        case .mobileMoney: return "Send to beneficiary mobile money recipients"
        }
    }

    var iconName: String {
        switch self {
        case .appUser: return "person.2.fill"
        case .mobileMoney: return "iphone.gen3.radiowaves.left.and.right"
        }
    }

    var accentColor: Color {
        switch self {
        case .appUser: return .blue
        case .mobileMoney: return Color(red: 0.69, green: 0.52, blue: 0.10)
        }
    }
}

struct WalletTransactView: View {
    let user: AppSessionUser

    @Environment(\.openURL) private var openURL
    @StateObject private var viewModel = WalletTransactViewModel()
    @State private var selectedRoute: WalletRecipientLane? = nil
    @State private var recipientLane: WalletRecipientLane = .appUser
    @State private var showAddRecipientSheet = false
    @State private var showMobileRecipientSheet = false
    @State private var showAppUserRecipientSheet = false
    @State private var showFundingPicker = false
    @State private var showMobileHistorySheet = false
    @State private var showAppUserHistorySheet = false
    @State private var showConfirmTransferAlert = false

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                balanceCard
                destinationRouterCard
                if selectedRoute != nil {
                    laneFlowHeaderCard
                    stepOneRecipientCard
                    if recipientLane == .appUser {
                        stepTwoDestinationCard
                    }
                    stepThreeAmountCard
                    stepFourFundingCard
                    submitCard
                    transactionHistoryCard
                } else {
                    routeStartHintCard
                }
            }
            .padding(16)
        }
        .background(Color(.systemGroupedBackground))
        .navigationTitle("Send Money")
        .task { await viewModel.refresh(uid: user.uid) }
        .onAppear { selectedRoute = nil }
        .onChange(of: recipientLane) { _, lane in
            selectedRoute = lane
            switch lane {
            case .appUser:
                if viewModel.destinationType == .beneficiary {
                    viewModel.destinationType = .wallet
                }
            case .mobileMoney:
                viewModel.destinationType = .beneficiary
            }
        }
        .onChange(of: viewModel.destinationType) { _, destination in
            let resolvedLane: WalletRecipientLane = destination == .beneficiary ? .mobileMoney : .appUser
            recipientLane = resolvedLane
            if selectedRoute != nil {
                selectedRoute = resolvedLane
            }
        }
        .sheet(isPresented: $showAddRecipientSheet) {
            AddBeneficiarySheet(viewModel: viewModel, isPresented: $showAddRecipientSheet)
        }
        .sheet(isPresented: $showMobileRecipientSheet) {
            MobileRecipientSheet(
                recipients: viewModel.sortedBeneficiariesByRecency,
                selectedRecipientId: $viewModel.selectedBeneficiaryId,
                recencyText: { recipient in
                    relativeTimeText(for: viewModel.lastTransferDate(for: recipient))
                },
                label: beneficiaryLabel,
                onAddRecipient: {
                    showMobileRecipientSheet = false
                    showAddRecipientSheet = true
                }
            )
        }
        .sheet(isPresented: $showAppUserRecipientSheet) {
            AppUserRecipientSheet(
                recentRecipients: viewModel.appUserRecipients,
                users: viewModel.appUserRecipientDirectoryUsers,
                selectedRecipientId: $viewModel.selectedAppUserRecipientId,
                onSelectRecent: { recipient in
                    viewModel.selectAppUserRecipient(recipient)
                },
                onSelect: { user in
                    viewModel.selectAppUser(user)
                }
            )
        }
        .sheet(isPresented: $showFundingPicker) {
            FundingOptionSearchSheet(
                options: viewModel.fundingPickerOptions,
                selectedOptionId: $viewModel.selectedFundingMethodId
            )
        }
        .sheet(isPresented: $showMobileHistorySheet) {
            TransactionHistorySearchSheet(
                title: "Mobile Money History",
                prompt: "Search mobile transactions",
                items: viewModel.recentMobileMoneyActivity,
                selectedTransactionId: $viewModel.selectedRecentActivityId
            )
        }
        .sheet(isPresented: $showAppUserHistorySheet) {
            TransactionHistorySearchSheet(
                title: "App User History",
                prompt: "Search app user transactions",
                items: viewModel.recentAppUserActivity,
                selectedTransactionId: $viewModel.selectedAppUserActivityId
            )
        }
        .alert("Confirm Transfer", isPresented: $showConfirmTransferAlert) {
            Button("Cancel", role: .cancel) {}
            Button("Confirm Send") {
                Task { await viewModel.submit() }
            }
        } message: {
            Text(viewModel.confirmationSummaryText)
        }
        .alert("Error", isPresented: Binding(
            get: { viewModel.errorMessage != nil },
            set: { if !$0 { viewModel.errorMessage = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(viewModel.errorMessage ?? "Unknown error")
        }
    }

    @ViewBuilder
    private var balanceCard: some View {
        CardContainer(background: Color.blue.opacity(0.92)) {
            VStack(alignment: .leading, spacing: 8) {
                Text("Available Wallet Balance")
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.84))
                Text(balanceText)
                    .font(.title.weight(.bold))
                    .foregroundStyle(.white)
                if viewModel.isWalletInsufficient {
                    Text("Insufficient wallet balance for this transfer.")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(Capsule().fill(Color.red.opacity(0.35)))
                }
            }
        }
    }

    @ViewBuilder
    private var destinationRouterCard: some View {
        CardContainer(background: Color.yellow.opacity(0.11)) {
            VStack(alignment: .leading, spacing: 12) {
                Label("Choose Transfer Destination", systemImage: "square.grid.2x2.fill")
                    .font(.headline)
                    .foregroundStyle(.primary)

                Text("Start by choosing where this transfer should go.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)

                LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                    routeOptionCard(.appUser)
                    routeOptionCard(.mobileMoney)
                }
            }
        }
    }

    @ViewBuilder
    private func routeOptionCard(_ lane: WalletRecipientLane) -> some View {
        let isSelected = selectedRoute == lane
        Button {
            activateRoute(lane)
        } label: {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Image(systemName: lane.iconName)
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(lane.accentColor)
                        .frame(width: 34, height: 34)
                        .background(Circle().fill(lane.accentColor.opacity(0.14)))
                    Spacer()
                    if isSelected {
                        Label("Selected", systemImage: "checkmark.circle.fill")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.primary)
                    }
                }

                Text(lane.title)
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(.primary)

                Text(lane.subtitle)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .lineLimit(3)
            }
            .frame(maxWidth: .infinity, minHeight: 130, alignment: .topLeading)
            .padding(12)
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(Color(.secondarySystemBackground))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .stroke((isSelected ? lane.accentColor : lane.accentColor.opacity(0.2)), lineWidth: isSelected ? 2 : 1)
            )
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private var laneFlowHeaderCard: some View {
        CardContainer(background: laneAccentColor.opacity(0.12)) {
            VStack(alignment: .leading, spacing: 10) {
                Label(
                    recipientLane == .appUser ? "App User Transfer Flow" : "Mobile Money Transfer Flow",
                    systemImage: recipientLane == .appUser ? "person.crop.square.fill" : "iphone.gen3.radiowaves.left.and.right"
                )
                .font(.headline)
                .foregroundStyle(.primary)

                HStack(spacing: 8) {
                    NavigationLink {
                        PaymentMethodsView(user: user)
                    } label: {
                        stepActionButton(title: "Manage Payment Methods", icon: "creditcard", tint: laneAccentColor)
                    }
                    .buttonStyle(.plain)

                    Button {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            selectedRoute = nil
                        }
                    } label: {
                        stepActionButton(title: "Change Destination", icon: "arrow.uturn.backward.circle", tint: .gray)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    @ViewBuilder
    private var routeStartHintCard: some View {
        CardContainer(background: Color.gray.opacity(0.09)) {
            VStack(alignment: .leading, spacing: 8) {
                Label("Destination First", systemImage: "hand.tap.fill")
                    .font(.headline)
                    .foregroundStyle(.secondary)
                Text("Select App User or Mobile Money above to open the transfer flow.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder
    private var stepOneRecipientCard: some View {
        CardContainer(background: recipientSectionBackground) {
            VStack(alignment: .leading, spacing: 12) {
                Label("Step 1 • Choose Recipient", systemImage: "person.crop.circle.badge.checkmark")
                    .font(.headline)
                    .foregroundStyle(.primary)

                if recipientLane == .appUser {
                    appUserRecipientSection
                } else {
                    mobileRecipientSection
                }
            }
        }
    }

    @ViewBuilder
    private var appUserRecipientSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("App User Section", systemImage: "person.crop.square")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.primary)

            Button {
                showAppUserRecipientSheet = true
            } label: {
                stepActionButton(title: "Recipients", icon: "person.2.fill", tint: .blue)
            }
            .buttonStyle(.plain)

            TextField("Search App User by Name / Phone / Email", text: $viewModel.appUserSearchQuery)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .textFieldStyle(.roundedBorder)

            if !viewModel.recipientUserId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text(viewModel.selectedAppUserName)
                        .font(.subheadline.weight(.semibold))
                    Text(viewModel.selectedAppUserSubtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: 10)
                        .fill(Color.blue.opacity(0.07))
                )
            }

            if !viewModel.appUserSearchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
               viewModel.filteredAppUserSearchResults.isEmpty {
                Text("No app users found.")
                    .foregroundStyle(.secondary)
            } else {
                VStack(spacing: 8) {
                    ForEach(viewModel.filteredAppUserSearchResults.prefix(6), id: \.id) { candidate in
                        Button {
                            viewModel.selectAppUser(candidate)
                        } label: {
                            HStack(spacing: 10) {
                                Circle()
                                    .fill(Color.blue.opacity(0.15))
                                    .frame(width: 34, height: 34)
                                    .overlay(
                                        Text(String(candidate.name.prefix(1)).uppercased())
                                            .font(.subheadline.weight(.bold))
                                            .foregroundStyle(.blue)
                                    )
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(candidate.name)
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(.primary)
                                    Text((candidate.phoneNumber.isEmpty ? candidate.email : "\(candidate.phoneNumber) • \(candidate.email)"))
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                if candidate.uid == viewModel.recipientUserId.trimmingCharacters(in: .whitespacesAndNewlines) {
                                    Image(systemName: "checkmark.circle.fill")
                                        .foregroundStyle(.green)
                                }
                            }
                            .padding(10)
                            .background(
                                RoundedRectangle(cornerRadius: 10)
                                    .fill(Color(.secondarySystemGroupedBackground))
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color.blue.opacity(0.08))
        )
    }

    @ViewBuilder
    private var mobileRecipientSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("Mobile Money Section", systemImage: "iphone.gen3.radiowaves.left.and.right")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.primary)

            Button {
                showMobileRecipientSheet = true
            } label: {
                stepActionButton(title: "Recipients", icon: "person.2.wave.2.fill", tint: mobileMoneyAccentColor)
            }
            .buttonStyle(.plain)

            if viewModel.beneficiaries.isEmpty {
                Text("No recipients found. Use Recipients to add one.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            } else {
                VStack(alignment: .leading, spacing: 4) {
                    Text(selectedRecipientLabel)
                        .font(.subheadline.weight(.semibold))
                    if let recipient = viewModel.sortedBeneficiariesByRecency.first(where: { $0.id == viewModel.selectedBeneficiaryId }) {
                        Text(relativeTimeText(for: viewModel.lastTransferDate(for: recipient)))
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: 10)
                        .fill(mobileMoneySurfaceColor)
                )
            }
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(mobileMoneySurfaceColor)
        )
    }

    @ViewBuilder
    private var stepTwoDestinationCard: some View {
        CardContainer(background: Color.teal.opacity(0.09)) {
            VStack(alignment: .leading, spacing: 12) {
                Label("Step 2 • Destination", systemImage: "point.topleft.down.curvedto.point.bottomright.up")
                    .font(.headline)
                    .foregroundStyle(.primary)

                HStack(spacing: 8) {
                    destinationChip(.wallet, isAvailable: true)
                    destinationChip(.card, isAvailable: viewModel.canSelectCardDestination)
                    destinationChip(.bank, isAvailable: viewModel.canSelectBankDestination)
                }

                if viewModel.isLoadingRecipientMethods &&
                    (viewModel.destinationType == .card || viewModel.destinationType == .bank) {
                    ProgressView("Loading recipient payout methods...")
                        .font(.footnote)
                }

                if let hint = viewModel.recipientDestinationHelpText, !hint.isEmpty {
                    Label(hint, systemImage: "info.circle")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }

                if viewModel.destinationType == .card || viewModel.destinationType == .bank {
                    payoutSetupStatusRow
                    recipientMethodPicker
                }
            }
        }
    }

    @ViewBuilder
    private func destinationChip(_ destination: WalletDestinationType, isAvailable: Bool) -> some View {
        let isSelected = viewModel.destinationType == destination
        let isUnavailable = destination != .wallet && !isAvailable
        Button {
            viewModel.destinationType = destination
        } label: {
            HStack(spacing: 6) {
                Text(destinationChipTitle(destination))
                    .font(.subheadline.weight(.semibold))
                if isSelected {
                    Image(systemName: isUnavailable ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                        .font(.caption)
                } else if isUnavailable {
                    Image(systemName: "lock.circle")
                        .font(.caption)
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 10)
            .background(
                RoundedRectangle(cornerRadius: 10)
                    .fill(isSelected ? Color.teal.opacity(0.18) : Color(.secondarySystemGroupedBackground))
            )
            .foregroundStyle(
                isSelected
                    ? (isUnavailable ? .orange : .teal)
                    : (isUnavailable ? .secondary : .primary)
            )
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private var stepThreeAmountCard: some View {
        CardContainer(background: amountSectionBackground) {
            VStack(alignment: .leading, spacing: 12) {
                Label(recipientLane == .appUser ? "Step 3 • Amount" : "Step 2 • Amount", systemImage: "dollarsign.arrow.circlepath")
                    .font(.headline)
                    .foregroundStyle(.primary)

                HStack(spacing: 8) {
                    Text("$")
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(amountSectionAccent)
                    TextField("0.00", text: $viewModel.amountText)
                        .keyboardType(.decimalPad)
                        .font(.title3.weight(.semibold))
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .background(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(Color(.secondarySystemGroupedBackground))
                )

                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("From")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                        Text("United States (\(viewModel.fromCurrency))")
                            .font(.subheadline.weight(.semibold))
                    }
                    Spacer()
                    VStack(alignment: .trailing, spacing: 4) {
                        Text("To")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                        Text("\(viewModel.targetCountryDisplay) (\(viewModel.targetCurrencyDisplay))")
                            .font(.subheadline.weight(.semibold))
                            .multilineTextAlignment(.trailing)
                    }
                }

                if recipientLane == .appUser {
                    Label("Destination country auto-detected from recipient profile where available.", systemImage: "location.magnifyingglass")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                if let routingPreview = viewModel.recipientRoutingPreview, !routingPreview.isEmpty {
                    Label(routingPreview, systemImage: "iphone.gen3.radiowaves.left.and.right")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Group {
                    if viewModel.isFetchingQuote {
                        ProgressView("Calculating recipient amount...")
                            .font(.footnote)
                    } else if let quote = viewModel.quote {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("Rate: 1 \(quote.sourceCurrency) = \(String(format: "%.4f", quote.rate)) \(quote.targetCurrency)")
                            Text("Recipient gets: \(quote.targetCurrency) \(String(format: "%.2f", quote.recipientAmount))")
                                .fontWeight(.semibold)
                        }
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .fill(amountSectionAccent.opacity(0.12))
                        )
                    } else {
                        Text("Enter an amount to preview live conversion.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }

                if let conversionError = viewModel.conversionError, !conversionError.isEmpty {
                    Text(conversionError)
                        .font(.footnote)
                        .foregroundStyle(.orange)
                }
            }
        }
    }

    @ViewBuilder
    private var stepFourFundingCard: some View {
        CardContainer(background: Color.orange.opacity(0.09)) {
            VStack(alignment: .leading, spacing: 12) {
                Label(recipientLane == .appUser ? "Step 4 • Funding & Details" : "Step 3 • Funding & Details", systemImage: "creditcard.and.123")
                    .font(.headline)
                    .foregroundStyle(.primary)

                Button {
                    showFundingPicker = true
                } label: {
                    HStack(spacing: 8) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("Funding Source")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                            Text("\(viewModel.selectedFundingOption.title) • \(viewModel.selectedFundingOption.subtitle)")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.primary)
                                .lineLimit(1)
                        }
                        Spacer()
                        Image(systemName: "chevron.down")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
                    .background(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(Color(.secondarySystemGroupedBackground))
                    )
                }
                .buttonStyle(.plain)

                Text(viewModel.fundingSelectionHint)
                    .font(.caption)
                    .foregroundStyle(.secondary)

                if let assist = viewModel.fundingSetupAssistMessage, !assist.isEmpty {
                    Text(assist)
                        .font(.caption)
                        .foregroundStyle(.orange)
                }

                TextField("Note (optional)", text: $viewModel.note)
                    .textFieldStyle(.roundedBorder)
            }
        }
    }

    @ViewBuilder
    private func activityPreviewRow(_ item: WalletTransactionRecord) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(item.title)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                Text("\(item.type.uppercased()) • \(item.normalizedPayoutStatusLabel)")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Text(activityAmountText(item))
                .font(.subheadline.weight(.semibold))
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color(.secondarySystemGroupedBackground))
        )
    }

    @ViewBuilder
    private var submitCard: some View {
        CardContainer(background: Color.green.opacity(0.09)) {
            VStack(alignment: .leading, spacing: 10) {
                Label(recipientLane == .appUser ? "Confirm Transfer" : "Step 4 • Confirm Transfer", systemImage: "checkmark.seal.fill")
                    .font(.headline)
                    .foregroundStyle(.primary)

                if let status = viewModel.statusMessage, !status.isEmpty {
                    Text(status)
                        .font(.subheadline)
                        .foregroundStyle(.green)
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .fill(Color.green.opacity(0.1))
                        )
                }

                if viewModel.hasAfriexProviderBlock {
                    VStack(alignment: .leading, spacing: 10) {
                        Label(viewModel.afriexProviderBlockMessage, systemImage: "exclamationmark.triangle.fill")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.orange)

                        if let context = viewModel.transferSupportContext {
                            Text(supportContextSummary(context))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }

                        if let guidance = viewModel.afriexApiApprovalGuidance {
                            Text(guidance)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }

                        HStack(spacing: 8) {
                            Button {
                                if let url = viewModel.supportContactEmailURL() {
                                    openURL(url)
                                }
                            } label: {
                                Label("Contact Support", systemImage: "envelope.fill")
                                    .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(.orange)

                            Button("Dismiss") {
                                viewModel.clearTransferSupportContext()
                            }
                            .buttonStyle(.bordered)
                        }
                    }
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(Color.orange.opacity(0.10))
                    )
                }

                if let warning = viewModel.fundingValidationError {
                    Text(warning)
                        .font(.footnote)
                        .foregroundStyle(.orange)
                }

                Button {
                    guard !viewModel.isSubmitting else { return }
                    showConfirmTransferAlert = true
                } label: {
                    if viewModel.isSubmitting {
                        ProgressView()
                            .frame(maxWidth: .infinity)
                    } else {
                        Text("Confirm Transfer")
                            .fontWeight(.semibold)
                            .frame(maxWidth: .infinity)
                    }
                }
                .buttonStyle(.borderedProminent)
                .tint(recipientLane == .mobileMoney ? mobileMoneyAccentColor : .blue)
                .disabled(!viewModel.canSubmit)
            }
        }
    }

    @ViewBuilder
    private var transactionHistoryCard: some View {
        CardContainer(background: Color.teal.opacity(0.09)) {
            VStack(alignment: .leading, spacing: 10) {
                Label("Transaction History Activity", systemImage: "clock.arrow.circlepath")
                    .font(.headline)
                    .foregroundStyle(.primary)

                Button {
                    openHistorySheetForCurrentLane()
                } label: {
                    stepActionButton(
                        title: recipientLane == .appUser ? "Open App User History" : "Open Mobile Money History",
                        icon: "list.bullet.rectangle.portrait",
                        tint: .teal
                    )
                }
                .buttonStyle(.plain)

                if recentHistoryPreviewItems.isEmpty {
                    Text(recipientLane == .appUser ? "No app user transfer activity yet." : "No mobile money activity yet.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(recentHistoryPreviewItems) { item in
                        activityPreviewRow(item)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var payoutSetupStatusRow: some View {
        Label(
            viewModel.recipientHasPayoutAccount ? "Payout setup complete" : "Payout setup incomplete",
            systemImage: viewModel.recipientHasPayoutAccount ? "checkmark.seal.fill" : "exclamationmark.triangle.fill"
        )
        .font(.footnote)
        .foregroundStyle(viewModel.recipientHasPayoutAccount ? .green : .orange)
    }

    @ViewBuilder
    private var recipientMethodPicker: some View {
        if viewModel.filteredRecipientMethods.isEmpty {
            Text("No eligible \(viewModel.destinationType == .card ? "card" : "bank") payout methods found.")
                .font(.footnote)
                .foregroundStyle(.secondary)
        } else {
            Picker("Recipient payout method", selection: $viewModel.selectedRecipientMethodId) {
                ForEach(viewModel.filteredRecipientMethods) { method in
                    Text(methodLabel(method)).tag(viewModel.recipientMethodIdentifier(method))
                }
            }
        }
    }

    private var balanceText: String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .currency
        formatter.currencyCode = viewModel.summary.currency
        return formatter.string(from: NSNumber(value: viewModel.summary.balance))
            ?? "\(viewModel.summary.currency) \(String(format: "%.2f", viewModel.summary.balance))"
    }

    private var laneAccentColor: Color {
        recipientLane == .appUser ? .blue : mobileMoneyAccentColor
    }

    private var mobileMoneyAccentColor: Color {
        Color(red: 0.76, green: 0.62, blue: 0.21)
    }

    private var mobileMoneySurfaceColor: Color {
        Color(red: 1.0, green: 0.98, blue: 0.91)
    }

    private var recipientSectionBackground: Color {
        recipientLane == .appUser ? Color.blue.opacity(0.09) : mobileMoneySurfaceColor
    }

    private var amountSectionAccent: Color {
        recipientLane == .appUser ? .blue : mobileMoneyAccentColor
    }

    private var amountSectionBackground: Color {
        recipientLane == .appUser ? Color.blue.opacity(0.08) : mobileMoneySurfaceColor
    }

    private var activeHistoryItems: [WalletTransactionRecord] {
        recipientLane == .appUser ? viewModel.recentAppUserActivity : viewModel.recentMobileMoneyActivity
    }

    private var recentHistoryPreviewItems: [WalletTransactionRecord] {
        Array(activeHistoryItems.prefix(5))
    }

    private func openHistorySheetForCurrentLane() {
        if recipientLane == .appUser {
            showAppUserHistorySheet = true
        } else {
            showMobileHistorySheet = true
        }
    }

    private func activateRoute(_ lane: WalletRecipientLane) {
        withAnimation(.easeInOut(duration: 0.2)) {
            selectedRoute = lane
        }
        recipientLane = lane
    }

    private func destinationChipTitle(_ type: WalletDestinationType) -> String {
        switch type {
        case .wallet: return "Wallet"
        case .card: return "Card"
        case .bank: return "Bank"
        case .beneficiary: return "Recipient"
        }
    }

    private var selectedRecipientLabel: String {
        guard let selected = viewModel.beneficiaries.first(where: { $0.id == viewModel.selectedBeneficiaryId }) else {
            return "Choose recipient"
        }
        return beneficiaryLabel(selected)
    }

    private func beneficiaryLabel(_ item: BeneficiaryRecord) -> String {
        let name = item.name ?? "Recipient"
        let suffix = [item.network, item.phone].compactMap { $0 }.joined(separator: " - ")
        return suffix.isEmpty ? name : "\(name) - \(suffix)"
    }

    private func activityAmountText(_ item: WalletTransactionRecord) -> String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .currency
        formatter.currencyCode = viewModel.summary.currency
        let absolute = abs(item.amount)
        return formatter.string(from: NSNumber(value: absolute))
            ?? "\(viewModel.summary.currency) \(String(format: "%.2f", absolute))"
    }

    private func methodLabel(_ method: PaymentMethodRecord) -> String {
        let primary = (method.bankName ?? method.brand ?? method.type ?? "Method").capitalized
        let last4 = (method.last4 ?? "0000")
        return "\(primary) ...\(last4)"
    }

    private func relativeTimeText(for date: Date?) -> String {
        guard let date else { return "No recent transfer yet" }
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .short
        return "Last transfer \(formatter.localizedString(for: date, relativeTo: Date()))"
    }

    private func supportContextSummary(_ context: TransferSupportContext) -> String {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .medium
        let timestampText = formatter.string(from: context.timestamp)
        let payoutRequestId = context.payoutRequestId?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false ?
            context.payoutRequestId ?? "N/A" :
            "N/A"
        let verificationId = context.beneficiaryVerificationId?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false ?
            context.beneficiaryVerificationId ?? "N/A" :
            "N/A"
        var lines = [
            "User ID: \(context.userId)",
            "Timestamp: \(timestampText)",
            "Payout Request ID: \(payoutRequestId)",
            "Beneficiary verification ID: \(verificationId)"
        ]
        if let reason = context.backendReason?.trimmingCharacters(in: .whitespacesAndNewlines), !reason.isEmpty {
            lines.append("Server message: \(reason)")
        }
        return lines.joined(separator: "\n")
    }

    @ViewBuilder
    private func stepActionButton(title: String, icon: String, tint: Color = .blue) -> some View {
        HStack(spacing: 8) {
            Image(systemName: icon)
                .font(.caption)
                .foregroundStyle(tint)
            Text(title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.primary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: 10)
                .fill(tint.opacity(0.08))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .stroke(tint.opacity(0.16), lineWidth: 1)
        )
    }
}

private struct CardContainer<Content: View>: View {
    var background: Color = Color(.secondarySystemBackground)
    @ViewBuilder var content: Content

    var body: some View {
        VStack { content }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(14)
            .background(background)
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .stroke(Color(.separator).opacity(0.6), lineWidth: 0.8)
            )
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .shadow(color: .black.opacity(0.04), radius: 8, y: 3)
    }
}

private struct AppUserRecipientSheet: View {
    let recentRecipients: [AppUserRecipientOption]
    let users: [DirectoryUserRecord]
    @Binding var selectedRecipientId: String
    let onSelectRecent: (AppUserRecipientOption) -> Void
    let onSelect: (DirectoryUserRecord) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var searchQuery = ""
    @State private var visibleCount = 30
    private let pageSize = 30

    private var recentRecipientIds: Set<String> {
        Set(recentRecipients.map(\.uid))
    }

    private var filteredRecentRecipients: [AppUserRecipientOption] {
        let query = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !query.isEmpty else { return recentRecipients }
        return recentRecipients.filter { recipient in
            recipient.name.lowercased().contains(query)
                || (recipient.phoneNumber ?? "").lowercased().contains(query)
        }
    }

    private var filteredUsers: [DirectoryUserRecord] {
        let query = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let nonRecentUsers = users.filter { !recentRecipientIds.contains($0.uid) }
        guard !query.isEmpty else { return nonRecentUsers }
        return nonRecentUsers.filter { user in
            user.name.lowercased().contains(query)
                || user.phoneNumber.lowercased().contains(query)
                || user.email.lowercased().contains(query)
        }
    }

    private var visibleUsers: [DirectoryUserRecord] {
        Array(filteredUsers.prefix(visibleCount))
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    TextField("Search by name, phone, or email", text: $searchQuery)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                } header: {
                    Text("Search")
                }

                if !filteredRecentRecipients.isEmpty {
                    Section {
                        ForEach(filteredRecentRecipients) { recipient in
                            Button {
                                onSelectRecent(recipient)
                                dismiss()
                            } label: {
                                HStack(spacing: 10) {
                                    Circle()
                                        .fill(Color.blue.opacity(0.15))
                                        .frame(width: 34, height: 34)
                                        .overlay(
                                            Text(String(recipient.name.prefix(1)).uppercased())
                                                .font(.subheadline.weight(.bold))
                                                .foregroundStyle(.blue)
                                        )
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(recipient.name)
                                            .font(.subheadline.weight(.semibold))
                                            .foregroundStyle(.primary)
                                        Text(
                                            recipient.phoneNumber?
                                                .trimmingCharacters(in: .whitespacesAndNewlines)
                                                .isEmpty == false
                                            ? (recipient.phoneNumber ?? "")
                                            : "Recent app user recipient"
                                        )
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    if recipient.uid == selectedRecipientId {
                                        Label("Selected", systemImage: "checkmark.circle.fill")
                                            .font(.caption.weight(.semibold))
                                            .foregroundStyle(.primary)
                                    }
                                }
                            }
                            .buttonStyle(.plain)
                        }
                    } header: {
                        Text(searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Saved / Recent Recipients" : "Matching Saved Recipients")
                    }
                }

                if filteredRecentRecipients.isEmpty && filteredUsers.isEmpty {
                    Text("No users found.")
                        .foregroundStyle(.secondary)
                } else if !filteredUsers.isEmpty {
                    Section {
                        ForEach(visibleUsers, id: \.id) { user in
                            Button {
                                onSelect(user)
                                dismiss()
                            } label: {
                                HStack(spacing: 10) {
                                    Circle()
                                        .fill(Color.blue.opacity(0.15))
                                        .frame(width: 34, height: 34)
                                        .overlay(
                                            Text(String(user.name.prefix(1)).uppercased())
                                                .font(.subheadline.weight(.bold))
                                                .foregroundStyle(.blue)
                                        )
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(user.name)
                                            .font(.subheadline.weight(.semibold))
                                            .foregroundStyle(.primary)
                                        Text("\(user.phoneNumber) • \(user.email)")
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    if user.uid == selectedRecipientId {
                                        Label("Selected", systemImage: "checkmark.circle.fill")
                                            .font(.caption.weight(.semibold))
                                            .foregroundStyle(.primary)
                                    }
                                }
                            }
                            .buttonStyle(.plain)
                        }

                        if visibleUsers.count < filteredUsers.count {
                            Button {
                                visibleCount += pageSize
                            } label: {
                                Label("Load more users", systemImage: "arrow.down.circle")
                                    .font(.subheadline.weight(.semibold))
                                    .frame(maxWidth: .infinity, alignment: .center)
                            }
                            .buttonStyle(.plain)
                        }
                    } header: {
                        Text(searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "All App Users" : "Matching App Users")
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(
                LinearGradient(
                    colors: [
                        Color(.systemGroupedBackground),
                        Color(.secondarySystemGroupedBackground).opacity(0.38)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .ignoresSafeArea()
            )
            .navigationTitle("App User Recipients")
            .onChange(of: searchQuery) { _, _ in
                visibleCount = pageSize
            }
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }
}

private struct MobileRecipientSheet: View {
    let recipients: [BeneficiaryRecord]
    @Binding var selectedRecipientId: String
    let recencyText: (BeneficiaryRecord) -> String
    let label: (BeneficiaryRecord) -> String
    let onAddRecipient: () -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var searchQuery = ""

    private var filteredRecipients: [BeneficiaryRecord] {
        let query = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !query.isEmpty else { return recipients }
        return recipients.filter { recipient in
            let name = (recipient.name ?? "").lowercased()
            let phone = (recipient.phone ?? "").lowercased()
            let network = (recipient.network ?? "").lowercased()
            return name.contains(query) || phone.contains(query) || network.contains(query)
        }
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    TextField("Search recipient", text: $searchQuery)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                } header: {
                    Text("Search")
                }

                Section {
                    Text("Most recent recipients appear first.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    Button {
                        dismiss()
                        onAddRecipient()
                    } label: {
                        Label("Add Recipient", systemImage: "plus.circle.fill")
                    }
                }

                if filteredRecipients.isEmpty {
                    Text("No recipients found.")
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(Array(filteredRecipients.enumerated()), id: \.offset) { _, recipient in
                        Button {
                            selectedRecipientId = recipient.id ?? selectedRecipientId
                            dismiss()
                        } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(label(recipient))
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(.primary)
                                    Text(recencyText(recipient))
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                if recipient.id == selectedRecipientId {
                                    Image(systemName: "checkmark.circle.fill")
                                        .foregroundStyle(.green)
                                }
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(
                LinearGradient(
                    colors: [
                        Color(.systemGroupedBackground),
                        Color(.secondarySystemGroupedBackground).opacity(0.38)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .ignoresSafeArea()
            )
            .navigationTitle("Mobile Money Recipients")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Add") {
                        dismiss()
                        onAddRecipient()
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }
}

private struct FundingOptionSearchSheet: View {
    let options: [WalletFundingOption]
    @Binding var selectedOptionId: String

    @Environment(\.dismiss) private var dismiss
    @State private var searchQuery = ""

    private var filteredOptions: [WalletFundingOption] {
        let query = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !query.isEmpty else { return options }
        return options.filter { option in
            option.title.lowercased().contains(query)
                || option.subtitle.lowercased().contains(query)
                || (option.unavailableReason ?? "").lowercased().contains(query)
        }
    }

    var body: some View {
        NavigationStack {
            List {
                if filteredOptions.isEmpty {
                    Text("No funding sources found.")
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(filteredOptions) { option in
                        Button {
                            guard option.isSelectable else { return }
                            selectedOptionId = option.id
                            dismiss()
                        } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(option.title)
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(option.isSelectable ? .primary : .secondary)
                                    Text(option.subtitle)
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                    if let reason = option.unavailableReason, !reason.isEmpty {
                                        Text(reason)
                                            .font(.caption2)
                                            .foregroundStyle(.orange)
                                            .multilineTextAlignment(.leading)
                                    }
                                }
                                Spacer()
                                if option.id == selectedOptionId && option.isSelectable {
                                    Image(systemName: "checkmark.circle.fill")
                                        .foregroundStyle(.green)
                                } else if !option.isSelectable {
                                    Image(systemName: "lock.fill")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                        .buttonStyle(.plain)
                        .disabled(!option.isSelectable)
                        .opacity(option.isSelectable ? 1 : 0.72)
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(
                LinearGradient(
                    colors: [
                        Color(.systemGroupedBackground),
                        Color(.secondarySystemGroupedBackground).opacity(0.38)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .ignoresSafeArea()
            )
            .searchable(text: $searchQuery, prompt: "Search funding method")
            .navigationTitle("Funding Source")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }
}

private struct TransactionHistorySearchSheet: View {
    let title: String
    let prompt: String
    let items: [WalletTransactionRecord]
    @Binding var selectedTransactionId: String

    @Environment(\.dismiss) private var dismiss
    @State private var searchQuery = ""

    private var filteredItems: [WalletTransactionRecord] {
        let query = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !query.isEmpty else { return items }
        return items.filter { item in
            item.title.lowercased().contains(query)
                || item.type.lowercased().contains(query)
                || item.status.lowercased().contains(query)
                || item.normalizedPayoutStatusLabel.lowercased().contains(query)
                || (item.source ?? "").lowercased().contains(query)
                || (item.note ?? "").lowercased().contains(query)
        }
    }

    var body: some View {
        NavigationStack {
            List {
                if filteredItems.isEmpty {
                    Text("No transactions found.")
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(filteredItems) { item in
                        Button {
                            selectedTransactionId = item.id
                            dismiss()
                        } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(item.title)
                                        .font(.subheadline)
                                        .foregroundStyle(.primary)
                                    Text("\(item.type.uppercased()) • \(item.normalizedPayoutStatusLabel)")
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                if item.id == selectedTransactionId {
                                    Image(systemName: "checkmark.circle.fill")
                                        .foregroundStyle(.green)
                                }
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(
                LinearGradient(
                    colors: [
                        Color(.systemGroupedBackground),
                        Color(.secondarySystemGroupedBackground).opacity(0.38)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .ignoresSafeArea()
            )
            .searchable(text: $searchQuery, prompt: prompt)
            .navigationTitle(title)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }
}

private struct AddBeneficiarySheet: View {
    @ObservedObject var viewModel: WalletTransactViewModel
    @Binding var isPresented: Bool

    @State private var fullName = ""
    @State private var country = MobileMoneyCountryProfile.africanDefaults.first?.country ?? "Ghana"
    @State private var network = MobileMoneyCountryProfile.africanDefaults.first?.networks.first ?? "MTN"
    @State private var phone = ""

    @State private var localErrorMessage: String?

    private var availableCountries: [String] {
        MobileMoneyCountryProfile.africanCountries
    }

    private var selectedCountryProfile: MobileMoneyCountryProfile {
        MobileMoneyCountryProfile.profile(for: country) ?? MobileMoneyCountryProfile.africanDefaults[0]
    }

    private var availableNetworks: [String] {
        selectedCountryProfile.networks
    }

    private var dialCode: String {
        selectedCountryProfile.dialCode
    }

    private var normalizedPhone: String {
        phone.filter(\.isNumber)
    }

    private var phoneValidationMessage: String? {
        if normalizedPhone.isEmpty { return nil }
        if normalizedPhone.count < 7 { return "Phone number is too short." }
        if normalizedPhone.count > 15 { return "Phone number is too long." }
        return nil
    }

    private var canSubmit: Bool {
        !fullName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
            !country.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
            !network.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
            !normalizedPhone.isEmpty &&
            phoneValidationMessage == nil &&
            !viewModel.isCreatingBeneficiary
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    heroCard

                    if let msg = (localErrorMessage ?? viewModel.errorMessage)?.trimmingCharacters(in: .whitespacesAndNewlines),
                       !msg.isEmpty {
                        banner(tone: .error, message: msg)
                    }

                    recipientProfileCard
                }
                .padding(.horizontal, 16)
                .padding(.top, 12)
                .padding(.bottom, 24)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(
                LinearGradient(
                    colors: [
                        Color(.systemGroupedBackground),
                        Color(.secondarySystemGroupedBackground).opacity(0.38)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .ignoresSafeArea()
            )
            .navigationTitle("Add Recipient")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Cancel") { isPresented = false }
                }
            }
            .safeAreaInset(edge: .bottom) {
                bottomBar
            }
        }
    }

    private enum BannerTone {
        case error

        var icon: String { "xmark.octagon.fill" }
        var accent: Color { .red }
        var fill: Color { Color.red.opacity(0.10) }
        var stroke: Color { Color.red.opacity(0.20) }
    }

    @ViewBuilder
    private func banner(tone: BannerTone, message: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: tone.icon)
                .foregroundStyle(tone.accent)
            Text(message)
                .font(.footnote)
                .foregroundStyle(.secondary)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(tone.fill)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(tone.stroke, lineWidth: 1)
        )
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private var heroCard: some View {
        card(tint: .yellow) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "person.crop.circle.badge.plus")
                    .font(.headline.weight(.semibold))
                    .foregroundStyle(.orange)
                    .frame(width: 34, height: 34)
                    .background(Circle().fill(Color.orange.opacity(0.14)))

                VStack(alignment: .leading, spacing: 4) {
                    Text("Add Recipient")
                        .font(.headline.weight(.semibold))
                    Text("Register mobile money beneficiary details for faster transfers.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    @ViewBuilder
    private var recipientProfileCard: some View {
        card(tint: .yellow) {
            Text("Recipient Profile")
                .font(.headline.weight(.semibold))

            labeledField(title: "Full name", icon: "person.fill") {
                TextField("Full name", text: $fullName)
                    .textInputAutocapitalization(.words)
                    .autocorrectionDisabled()
            }

            CountrySelectionField(
                title: "Country",
                selection: $country,
                options: availableCountries,
                searchPrompt: "Search African countries"
            )
            .onChange(of: country) { _, selected in
                let first = MobileMoneyCountryProfile.profile(for: selected)?.networks.first ?? "MTN"
                network = first
            }

            Text("Country list matches server-supported mobile money corridors. Pick the closest mobile network; use “Mobile Money” if unsure.")
                .font(.caption)
                .foregroundStyle(.secondary)

            VStack(alignment: .leading, spacing: 8) {
                Text("Network")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(availableNetworks, id: \.self) { item in
                            Button {
                                network = item
                            } label: {
                                Text(item)
                                    .font(.subheadline.weight(.semibold))
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 8)
                                    .background(
                                        Capsule()
                                            .fill(network == item ? Color.yellow.opacity(0.32) : Color(.secondarySystemGroupedBackground))
                                    )
                                    .foregroundStyle(network == item ? Color(red: 0.69, green: 0.52, blue: 0.10) : .primary)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }

            VStack(alignment: .leading, spacing: 8) {
                Text("Phone number")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)

                HStack(spacing: 8) {
                    Text(dialCode)
                        .font(.body.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 8)
                        .background(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(Color(.secondarySystemGroupedBackground))
                        )

                    TextField("Local number", text: $phone)
                        .keyboardType(.phonePad)
                        .onChange(of: phone) { _, newValue in
                            let digits = newValue.filter(\.isNumber)
                            if digits != newValue {
                                phone = digits
                            }
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 10)
                        .background(Color(.tertiarySystemBackground))
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                }

                if let phoneValidationMessage {
                    Text(phoneValidationMessage)
                        .font(.footnote)
                        .foregroundStyle(.red)
                } else {
                    Text("Enter the local number without country code.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    @ViewBuilder
    private var bottomBar: some View {
        VStack(spacing: 10) {
            Button {
                localErrorMessage = nil
                Task {
                    await viewModel.addBeneficiary(
                        name: fullName,
                        country: country,
                        network: network,
                        phone: "\(dialCode)\(normalizedPhone)"
                    )
                    if viewModel.errorMessage == nil {
                        isPresented = false
                    } else {
                        localErrorMessage = viewModel.errorMessage
                    }
                }
            } label: {
                if viewModel.isCreatingBeneficiary {
                    ProgressView()
                        .tint(.white)
                        .frame(maxWidth: .infinity)
                } else {
                    Text("Add recipient")
                        .font(.subheadline.weight(.bold))
                        .frame(maxWidth: .infinity)
                }
            }
            .buttonStyle(.borderedProminent)
            .tint(.blue)
            .disabled(!canSubmit)

            Text("Next: select this recipient for a transfer.")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 16)
        .padding(.top, 10)
        .padding(.bottom, 12)
        .background(.ultraThinMaterial)
        .overlay(
            Rectangle()
                .frame(height: 0.5)
                .foregroundStyle(Color.white.opacity(0.18)),
            alignment: .top
        )
    }

    @ViewBuilder
    private func labeledField<Content: View>(title: String, icon: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: icon)
                    .foregroundStyle(.secondary)
                Text(title)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
            }

            content()
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .background(Color(.tertiarySystemBackground))
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
    }

    @ViewBuilder
    private func card<Content: View>(tint: Color, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            content()
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(Color(.systemBackground))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(tint.opacity(0.14), lineWidth: 1)
        )
    }
}
