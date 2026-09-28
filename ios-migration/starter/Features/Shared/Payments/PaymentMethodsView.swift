import SwiftUI
import UIKit

struct PaymentMethodsView: View {
    let user: AppSessionUser
    @StateObject private var viewModel = PaymentMethodsViewModel()

    @State private var showAddOptions = false
    @State private var showAddCardSheet = false
    @State private var showAddBankSheet = false
    @State private var showAddMobileMoneySheet = false
    @State private var relinkCardMethod: PaymentMethodRecord?

    @Environment(\.openURL) private var openURL

    private var totalMethods: Int {
        viewModel.cardMethods.count + viewModel.bankMethods.count + viewModel.mobileMoneyMethods.count
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                heroCard
                payoutSetupCard

                if let message = viewModel.statusMessage?.trimmingCharacters(in: .whitespacesAndNewlines),
                   !message.isEmpty {
                    paymentBanner(tone: .success, message: message)
                }
                if let message = viewModel.errorMessage?.trimmingCharacters(in: .whitespacesAndNewlines),
                   !message.isEmpty {
                    paymentBanner(tone: .error, message: message)
                }

                if hasCardRelinkRequirement {
                    relinkWarningCard
                }

                methodsSection(
                    title: "Cards",
                    subtitle: "Saved cards for wallet funding. Re-link any card that still shows a Stripe setup warning.",
                    methods: viewModel.cardMethods,
                    icon: "creditcard.fill",
                    tint: .blue
                )

                methodsSection(
                    title: "Bank Accounts",
                    subtitle: "Saved bank routes for payouts and settlements. Global banks use payout linking, and US banks also enable ACH funding.",
                    methods: viewModel.bankMethods,
                    icon: "building.columns.fill",
                    tint: .green
                )

                methodsSection(
                    title: "Mobile Money",
                    subtitle: "Mobile transfers and verification controls",
                    methods: viewModel.mobileMoneyMethods,
                    icon: "iphone.gen3.radiowaves.left.and.right",
                    tint: .indigo
                )
            }
            .padding(.horizontal, 16)
            .padding(.top, 12)
            .padding(.bottom, 28)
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
        .navigationTitle("Payment Methods")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    showAddOptions = true
                } label: {
                    Image(systemName: "plus")
                        .font(.headline.weight(.bold))
                        .foregroundStyle(.white)
                        .frame(width: 30, height: 30)
                        .background(
                            Circle()
                                .fill(
                                    LinearGradient(
                                        colors: [Color.blue, Color.cyan],
                                        startPoint: .topLeading,
                                        endPoint: .bottomTrailing
                                    )
                                )
                        )
                }
                .accessibilityLabel("Add Payment Method")
            }
        }
        .onAppear {
            viewModel.adoptLoggedInUser(user)
        }
        .task { await viewModel.refresh(user: user) }
        .refreshable { await viewModel.refresh(user: user) }
        .confirmationDialog("Add Payment Method", isPresented: $showAddOptions, titleVisibility: .visible) {
            Button("Card") { showAddCardSheet = true }
            Button("Bank Account") { showAddBankSheet = true }
            Button("Mobile Money") { showAddMobileMoneySheet = true }
            Button("Cancel", role: .cancel) {}
        }
        .sheet(isPresented: $showAddCardSheet) {
            AddCardSheet(viewModel: viewModel, isPresented: $showAddCardSheet)
        }
        .sheet(isPresented: $showAddBankSheet) {
            AddBankSheet(viewModel: viewModel, isPresented: $showAddBankSheet)
        }
        .sheet(isPresented: $showAddMobileMoneySheet) {
            AddMobileMoneySheet(viewModel: viewModel, isPresented: $showAddMobileMoneySheet)
        }
        .sheet(item: $relinkCardMethod) { method in
            RelinkCardSheet(viewModel: viewModel, method: method)
        }
        .alert("Error", isPresented: Binding(
            get: { viewModel.errorMessage != nil },
            set: { if !$0 { viewModel.errorMessage = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(viewModel.errorMessage ?? "Unknown error")
        }
        .alert("Status", isPresented: Binding(
            get: { viewModel.statusMessage != nil },
            set: { if !$0 { viewModel.statusMessage = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(viewModel.statusMessage ?? "")
        }
    }

    @ViewBuilder
    private var heroCard: some View {
        ZStack(alignment: .topTrailing) {
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [
                            Color(red: 0.07, green: 0.19, blue: 0.33),
                            Color(red: 0.12, green: 0.37, blue: 0.51),
                            Color(red: 0.10, green: 0.49, blue: 0.67)
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 24, style: .continuous)
                        .stroke(Color.white.opacity(0.18), lineWidth: 1)
                )

            VStack(alignment: .leading, spacing: 12) {
                Text("Wallet Payment Center")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.white.opacity(0.88))
                Text("Manage payout and payment routes")
                    .font(.title3.weight(.bold))
                    .foregroundStyle(.white)
                Text("Keep cards, banks, and mobile money methods organized for smooth wallet activity.")
                    .font(.subheadline)
                    .foregroundStyle(.white.opacity(0.88))

                HStack(spacing: 8) {
                    dashboardMetric(value: "\(totalMethods)", label: "Total")
                    dashboardMetric(value: "\(viewModel.cardMethods.count)", label: "Cards")
                    dashboardMetric(value: "\(viewModel.bankMethods.count)", label: "Banks")
                    dashboardMetric(value: "\(viewModel.mobileMoneyMethods.count)", label: "Mobile")
                }

                HStack(spacing: 10) {
                    quickAddPill(title: "Card", icon: "creditcard.fill") {
                        showAddCardSheet = true
                    }
                    quickAddPill(title: "Bank", icon: "building.columns.fill") {
                        showAddBankSheet = true
                    }
                    quickAddPill(title: "Mobile", icon: "iphone.gen3.radiowaves.left.and.right") {
                        showAddMobileMoneySheet = true
                    }
                }
            }
            .padding(18)

            if let payout = viewModel.payoutStatus, payout.payoutsEnabled {
                Label("Payouts Active", systemImage: "checkmark.seal.fill")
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
    private var payoutSetupCard: some View {
        PaymentCardContainer {
            VStack(alignment: .leading, spacing: 10) {
                Label("Payout Setup", systemImage: "arrow.left.arrow.right.circle.fill")
                    .font(.headline.weight(.semibold))
                    .foregroundStyle(.blue)
                Text("Complete setup to receive supported external wallet payouts.")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                if let payout = viewModel.payoutStatus {
                    statusRow("Has account", payout.hasAccount)
                    statusRow("Details submitted", payout.detailsSubmitted)
                    statusRow("Payouts enabled", payout.payoutsEnabled)
                    statusRow("Charges enabled", payout.chargesEnabled)
                    if !payout.currentlyDue.isEmpty {
                        Text("Still required: \(payout.currentlyDue.prefix(4).map(prettyStripeRequirement).joined(separator: ", "))")
                            .font(.caption)
                            .foregroundStyle(.orange)
                    }
                } else if viewModel.isLoading {
                    ProgressView("Loading payout status...")
                } else {
                    Text("Payout setup status unavailable.")
                        .foregroundStyle(.secondary)
                }

                HStack(spacing: 10) {
                    Button("Complete Setup") {
                        Task {
                            await viewModel.startPayoutSetup()
                            if let url = URL(string: viewModel.onboardingUrl), !viewModel.onboardingUrl.isEmpty {
                                openURL(url)
                            }
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(viewModel.isWorking)

                    Button("Refresh Link") {
                        Task {
                            await viewModel.createOnboardingLink()
                            if let url = URL(string: viewModel.onboardingUrl), !viewModel.onboardingUrl.isEmpty {
                                openURL(url)
                            }
                        }
                    }
                    .buttonStyle(.bordered)
                    .disabled(viewModel.isWorking)
                }

                if viewModel.isWorking {
                    ProgressView()
                        .controlSize(.small)
                }
            }
        }
    }

    @ViewBuilder
    private func methodsSection(
        title: String,
        subtitle: String,
        methods: [PaymentMethodRecord],
        icon: String,
        tint: Color
    ) -> some View {
        PaymentCardContainer {
            VStack(alignment: .leading, spacing: 10) {
                Label(title, systemImage: icon)
                    .font(.headline.weight(.semibold))
                    .foregroundStyle(tint)
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)

                if methods.isEmpty {
                    Text("No \(title.lowercased()) found.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .padding(.top, 2)
                } else {
                    ForEach(Array(methods.enumerated()), id: \.offset) { index, method in
                        methodRow(method, tint: tint)
                        if index < methods.count - 1 {
                            Divider()
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func methodRow(_ method: PaymentMethodRecord, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Text(viewModel.displayName(method))
                            .font(.subheadline.weight(.semibold))
                        if viewModel.isDefault(method) {
                            Text("Default")
                                .font(.caption2.weight(.bold))
                                .padding(.horizontal, 7)
                                .padding(.vertical, 3)
                                .background(Color.green.opacity(0.15))
                                .foregroundStyle(.green)
                                .clipShape(Capsule())
                        }
                    }
                    Text(viewModel.subtitle(method))
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    if let status = method.status, !status.isEmpty {
                        Text(status)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }

                    if let setupStatus = viewModel.setupStatusMessage(method) {
                        Text(setupStatus)
                            .font(.caption)
                            .foregroundStyle(.orange)
                    }
                }
                Spacer()
            }

            HStack(spacing: 8) {
                if !viewModel.isDefault(method) {
                    Button("Set Default") {
                        Task {
                            let result = await viewModel.setDefault(methodId: viewModel.methodId(method))
                            if result.success {
                                viewModel.statusMessage = result.message
                            } else {
                                viewModel.errorMessage = result.message
                            }
                        }
                    }
                    .buttonStyle(.bordered)
                    .tint(tint)
                    .disabled(viewModel.isWorking || viewModel.methodId(method).isEmpty)
                }

                if normalizedType(method) == "CARD" && method.requiresRelinkForCharges == true {
                    Button("Re-link Card") {
                        relinkCardMethod = method
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.orange)
                    .disabled(viewModel.isWorking || viewModel.methodId(method).isEmpty)
                }

                if normalizedType(method) == "MOBILE_MONEY" && viewModel.normalizedVerificationStatus(method) != "VERIFIED" {
                    Button("Verify Now") {
                        Task {
                            let result = await viewModel.requestMobileMoneyVerification(methodId: viewModel.methodId(method))
                            if result.success {
                                viewModel.statusMessage = result.message
                            } else {
                                viewModel.errorMessage = result.message
                            }
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(tint)
                    .disabled(viewModel.isWorking || viewModel.methodId(method).isEmpty)
                }

                Button("Delete", role: .destructive) {
                    Task {
                        let result = await viewModel.deletePaymentMethod(methodId: viewModel.methodId(method))
                        if result.success {
                            viewModel.statusMessage = result.message
                        } else {
                            viewModel.errorMessage = result.message
                        }
                    }
                }
                .buttonStyle(.bordered)
                .disabled(viewModel.isWorking || viewModel.methodId(method).isEmpty)
            }

            if normalizedType(method) == "MOBILE_MONEY",
               let verificationError = method.lastVerificationError,
               !verificationError.isEmpty,
               viewModel.normalizedVerificationStatus(method) == "FAILED" {
                Text(verificationError)
                    .font(.caption)
                    .foregroundStyle(.red)
            }
        }
    }

    @ViewBuilder
    private func statusRow(_ title: String, _ value: Bool) -> some View {
        HStack {
            Text(title)
                .font(.footnote)
            Spacer()
            Label(value ? "Yes" : "No", systemImage: value ? "checkmark.circle.fill" : "xmark.circle")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(value ? .green : .secondary)
        }
    }

    private func normalizedType(_ method: PaymentMethodRecord) -> String {
        (method.type ?? "").trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
    }

    private func prettyStripeRequirement(_ raw: String) -> String {
        raw
            .replacingOccurrences(of: ".", with: " ")
            .replacingOccurrences(of: "_", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .localizedCapitalized
    }

    private var hasCardRelinkRequirement: Bool {
        viewModel.cardMethods.contains { $0.requiresRelinkForCharges == true }
    }

    @ViewBuilder
    private var relinkWarningCard: some View {
        PaymentCardContainer {
            VStack(alignment: .leading, spacing: 8) {
                Label("Action required", systemImage: "exclamationmark.triangle.fill")
                    .font(.headline.weight(.semibold))
                    .foregroundStyle(.red)
                Text("One or more cards require re-linking before instant charges can be used.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text("Use the Re-link Card action on the affected card to refresh its Stripe charge setup.")
                    .font(.caption)
                    .foregroundStyle(.orange)
            }
        }
    }

    @ViewBuilder
    private func dashboardMetric(value: String, label: String) -> some View {
        VStack(spacing: 2) {
            Text(value)
                .font(.caption.weight(.bold))
                .foregroundStyle(.white)
            Text(label)
                .font(.caption2)
                .foregroundStyle(.white.opacity(0.86))
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    @ViewBuilder
    private func quickAddPill(title: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: icon)
                    .font(.caption.weight(.bold))
                Text(title)
                    .font(.caption.weight(.semibold))
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(.ultraThinMaterial, in: Capsule())
            .foregroundStyle(.white)
        }
        .buttonStyle(.plain)
    }

    private enum PaymentBannerTone {
        case success
        case error

        var icon: String {
            switch self {
            case .success: return "checkmark.seal.fill"
            case .error: return "xmark.octagon.fill"
            }
        }

        var tint: Color {
            switch self {
            case .success: return .mint
            case .error: return .orange
            }
        }

        var background: Color {
            switch self {
            case .success: return Color.mint.opacity(0.10)
            case .error: return Color.orange.opacity(0.10)
            }
        }
    }

    @ViewBuilder
    private func paymentBanner(tone: PaymentBannerTone, message: String) -> some View {
        PaymentCardContainer(background: tone.background) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: tone.icon)
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(tone.tint)
                    .accessibilityHidden(true)
                Text(message)
                    .font(.footnote)
                    .foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

private struct PaymentCardContainer<Content: View>: View {
    @ViewBuilder var content: Content
    var background: Color = Color(.secondarySystemBackground)

    var body: some View {
        VStack { content }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(14)
            .background(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(background)
                    .background(
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .fill(.ultraThinMaterial)
                            .opacity(0.55)
                    )
            )
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .stroke(Color.white.opacity(0.16), lineWidth: 1)
            )
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .shadow(color: Color.black.opacity(0.06), radius: 14, x: 0, y: 8)
    }
}

private struct AddCardSheet: View {
    @ObservedObject var viewModel: PaymentMethodsViewModel
    @Binding var isPresented: Bool

    @State private var name = ""
    @State private var number = ""
    @State private var expiry = ""
    @State private var cvc = ""

    var body: some View {
        NavigationStack {
            ZStack {
                LinearGradient(
                    colors: [
                        Color(.systemGroupedBackground),
                        Color(.secondarySystemGroupedBackground).opacity(0.55)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .ignoresSafeArea()

                ScrollView(showsIndicators: false) {
                    VStack(spacing: 14) {
                        PaymentCardContainer {
                            VStack(alignment: .leading, spacing: 8) {
                                Label("Card Details", systemImage: "creditcard.fill")
                                    .font(.headline.weight(.semibold))
                                    .foregroundStyle(.blue)

                                TextField("Cardholder Name", text: $name)
                                    .textContentType(.name)

                                TextField("Card Number", text: $number)
                                    .keyboardType(.numberPad)
                                    .textContentType(.creditCardNumber)

                                HStack(spacing: 10) {
                                    TextField("Expiry (MM/YY)", text: $expiry)
                                        .keyboardType(.numbersAndPunctuation)
                                    TextField("CVC", text: $cvc)
                                        .keyboardType(.numberPad)
                                        .textContentType(.creditCardSecurityCode)
                                }
                            }
                        }

                        PaymentCardContainer(background: Color.blue.opacity(0.06)) {
                            HStack(alignment: .top, spacing: 10) {
                                Image(systemName: "lock.shield.fill")
                                    .foregroundStyle(.blue)
                                    .accessibilityHidden(true)
                                Text("Cards are tokenized with Stripe before saving, then linked separately for wallet deposits and eligible payouts.")
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                                Spacer(minLength: 0)
                            }
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 12)
                    .padding(.bottom, 110)
                }
            }
            .navigationTitle("Add Card")
            .navigationBarTitleDisplayMode(.inline)
            .safeAreaInset(edge: .bottom) {
                PaymentCardContainer(background: Color(.secondarySystemGroupedBackground).opacity(0.55)) {
                    Button {
                        Task {
                            let result = await viewModel.addCard(name: name, number: number, expiry: expiry, cvc: cvc)
                            if result.success {
                                viewModel.statusMessage = result.message
                                isPresented = false
                            } else {
                                viewModel.errorMessage = result.message
                            }
                        }
                    } label: {
                        Text(viewModel.isWorking ? "Saving..." : "Save Card")
                            .font(.headline.weight(.semibold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 12)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.blue)
                    .disabled(viewModel.isWorking)
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 10)
            }
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Cancel") { isPresented = false }
                }
            }
        }
    }
}

private struct AddBankSheet: View {
    @ObservedObject var viewModel: PaymentMethodsViewModel
    @Binding var isPresented: Bool

    @State private var bankName = ""
    @State private var accountHolder = ""
    @State private var country = CountryDirectory.defaultSupportedBankCountry
    @State private var accountNumber = ""
    @State private var routingNumber = ""
    @State private var presenter: UIViewController?

    var body: some View {
        NavigationStack {
            ZStack {
                LinearGradient(
                    colors: [
                        Color(.systemGroupedBackground),
                        Color(.secondarySystemGroupedBackground).opacity(0.55)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .ignoresSafeArea()

                ScrollView(showsIndicators: false) {
                    VStack(spacing: 14) {
                        PaymentCardContainer {
                            VStack(alignment: .leading, spacing: 10) {
                                Label("Bank Details", systemImage: "building.columns.fill")
                                    .font(.headline.weight(.semibold))
                                    .foregroundStyle(.green)

                                TextField("Bank Name", text: $bankName)
                                TextField("Account Holder", text: $accountHolder)
                                    .textContentType(.name)

                                CountrySelectionField(
                                    title: "Country",
                                    selection: $country,
                                    options: CountryDirectory.supportedBankCountries,
                                    searchPrompt: "Search supported countries"
                                )

                                HStack {
                                    Text("Currency")
                                    Spacer()
                                    Text(selectedCurrency)
                                        .foregroundStyle(.secondary)
                                }

                                TextField(usesUsRoutingNumber ? "Account Number" : "Account Number or IBAN", text: $accountNumber)
                                    .keyboardType(usesUsRoutingNumber ? .numberPad : .asciiCapable)
                                    .textInputAutocapitalization(usesUsRoutingNumber ? .never : .characters)
                                    .autocorrectionDisabled()

                                if usesUsRoutingNumber {
                                    TextField("Routing Number", text: $routingNumber)
                                        .keyboardType(.numberPad)
                                }
                            }
                        }

                        if usesUsRoutingNumber {
                            PaymentCardContainer(background: Color.green.opacity(0.08)) {
                                VStack(alignment: .leading, spacing: 10) {
                                    Label("US Bank (Recommended)", systemImage: "link.circle.fill")
                                        .font(.headline.weight(.semibold))
                                        .foregroundStyle(.green)

                                    Text("Link your bank securely through Stripe Financial Connections (Android instant flow).")
                                        .font(.footnote)
                                        .foregroundStyle(.secondary)

                                    Button {
                                        guard let presenter else {
                                            viewModel.errorMessage = "Unable to start bank linking (presenter unavailable). Try again."
                                            return
                                        }
                                        Task {
                                            let result = await viewModel.addUsBankAccountViaFinancialConnections(
                                                label: bankName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "US Bank Account" : bankName,
                                                accountHolderName: accountHolder,
                                                email: nil,
                                                presenter: presenter
                                            )
                                            if result.success {
                                                viewModel.statusMessage = result.message
                                                isPresented = false
                                            } else {
                                                viewModel.errorMessage = result.message
                                            }
                                        }
                                    } label: {
                                        Text(viewModel.isWorking ? "Linking..." : "Link via Financial Connections")
                                            .font(.headline.weight(.semibold))
                                            .frame(maxWidth: .infinity)
                                            .padding(.vertical, 12)
                                    }
                                    .buttonStyle(.borderedProminent)
                                    .tint(.green)
                                    .disabled(viewModel.isWorking)
                                }
                            }
                        }

                        PaymentCardContainer(background: Color.green.opacity(0.06)) {
                            HStack(alignment: .top, spacing: 10) {
                                Image(systemName: "info.circle.fill")
                                    .foregroundStyle(.green)
                                    .accessibilityHidden(true)
                                Text(bankHelperText)
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                                Spacer(minLength: 0)
                            }
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 12)
                    .padding(.bottom, 110)
                }
            }
            .navigationTitle("Add Bank")
            .navigationBarTitleDisplayMode(.inline)
            .background(PresenterCaptureViewController(presenter: $presenter).frame(width: 0, height: 0))
            .onChange(of: country) { _, _ in
                if !usesUsRoutingNumber {
                    routingNumber = ""
                }
            }
            .safeAreaInset(edge: .bottom) {
                PaymentCardContainer(background: Color(.secondarySystemGroupedBackground).opacity(0.55)) {
                    Button {
                        Task {
                            let result = await viewModel.addBankAccount(
                                bankName: bankName,
                                accountHolderName: accountHolder,
                                accountNumber: accountNumber,
                                routingNumber: routingNumber,
                                countryCode: selectedCountryCode,
                                currency: selectedCurrency
                            )
                            if result.success {
                                viewModel.statusMessage = result.message
                                isPresented = false
                            } else {
                                viewModel.errorMessage = result.message
                            }
                        }
                    } label: {
                        Text(viewModel.isWorking ? "Saving..." : "Save Bank")
                            .font(.headline.weight(.semibold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 12)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.green)
                    .disabled(viewModel.isWorking)
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 10)
            }
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Cancel") { isPresented = false }
                }
            }
        }
    }

    private var selectedCountryCode: String {
        CountryDirectory.regionCode(forCountryName: country) ?? ""
    }

    private var selectedCurrency: String {
        CountryDirectory.currencyCode(forCountryName: country) ?? "USD"
    }

    private var usesUsRoutingNumber: Bool {
        selectedCountryCode == "US"
    }

    private var bankHelperText: String {
        if usesUsRoutingNumber {
            return "US bank accounts use routing plus account number; Stripe tokenizes before saving (Android parity)."
        }
        return "Global bank accounts use account number or IBAN; Stripe links for payouts like Android."
    }
}

private struct RelinkCardSheet: View {
    @ObservedObject var viewModel: PaymentMethodsViewModel
    let method: PaymentMethodRecord

    @Environment(\.dismiss) private var dismiss

    @State private var name: String
    @State private var number = ""
    @State private var expiry: String
    @State private var cvc = ""

    init(viewModel: PaymentMethodsViewModel, method: PaymentMethodRecord) {
        self._viewModel = ObservedObject(wrappedValue: viewModel)
        self.method = method
        _name = State(initialValue: method.cardHolderName ?? method.holderName ?? "")
        _expiry = State(initialValue: method.expiryDate ?? "")
    }

    var body: some View {
        NavigationStack {
            ZStack {
                LinearGradient(
                    colors: [
                        Color(.systemGroupedBackground),
                        Color(.secondarySystemGroupedBackground).opacity(0.55)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .ignoresSafeArea()

                ScrollView(showsIndicators: false) {
                    VStack(spacing: 14) {
                        PaymentCardContainer {
                            VStack(alignment: .leading, spacing: 10) {
                                Label("Card Details", systemImage: "creditcard.fill")
                                    .font(.headline.weight(.semibold))
                                    .foregroundStyle(.orange)

                                TextField("Cardholder Name", text: $name)
                                TextField("Card Number", text: $number)
                                    .keyboardType(.numberPad)
                                HStack(spacing: 10) {
                                    TextField("Expiry (MM/YY)", text: $expiry)
                                        .keyboardType(.numbersAndPunctuation)
                                    TextField("CVC", text: $cvc)
                                        .keyboardType(.numberPad)
                                }
                            }
                        }

                        PaymentCardContainer(background: Color.orange.opacity(0.06)) {
                            HStack(alignment: .top, spacing: 10) {
                                Image(systemName: "arrow.triangle.2.circlepath.circle.fill")
                                    .foregroundStyle(.orange)
                                    .accessibilityHidden(true)
                                Text("Enter the full card details again so Stripe can refresh charge access for this saved card.")
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                                Spacer(minLength: 0)
                            }
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 12)
                    .padding(.bottom, 110)
                }
            }
            .navigationTitle("Re-link Card")
            .navigationBarTitleDisplayMode(.inline)
            .safeAreaInset(edge: .bottom) {
                PaymentCardContainer(background: Color(.secondarySystemGroupedBackground).opacity(0.55)) {
                    Button {
                        Task {
                            let result = await viewModel.relinkCard(
                                methodId: viewModel.methodId(method),
                                name: name,
                                number: number,
                                expiry: expiry,
                                cvc: cvc
                            )
                            if result.success {
                                viewModel.statusMessage = result.message
                                dismiss()
                            } else {
                                viewModel.errorMessage = result.message
                            }
                        }
                    } label: {
                        Text(viewModel.isWorking ? "Saving..." : "Save")
                            .font(.headline.weight(.semibold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 12)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.orange)
                    .disabled(viewModel.isWorking || viewModel.methodId(method).isEmpty)
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 10)
            }
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
    }
}

private struct PresenterCaptureViewController: UIViewControllerRepresentable {
    @Binding var presenter: UIViewController?

    func makeUIViewController(context: Context) -> UIViewController {
        let controller = UIViewController()
        controller.view.isHidden = true
        DispatchQueue.main.async {
            presenter = controller
        }
        return controller
    }

    func updateUIViewController(_ uiViewController: UIViewController, context: Context) {
        DispatchQueue.main.async {
            presenter = uiViewController
        }
    }
}

private struct AddMobileMoneySheet: View {
    @ObservedObject var viewModel: PaymentMethodsViewModel
    @Binding var isPresented: Bool

    @State private var phone = ""
    @State private var registeredName = ""
    @State private var country = MobileMoneyCountryProfile.africanDefaults.first?.country ?? "Ghana"
    @State private var network = MobileMoneyCountryProfile.africanDefaults.first?.networks.first ?? "MTN"
    @State private var dialCode = MobileMoneyCountryProfile.africanDefaults.first?.dialCode ?? "+233"
    @State private var currency = MobileMoneyCountryProfile.africanDefaults.first?.currency ?? "GHS"
    @State private var otpCode = ""
    @State private var isSendingOtp = false
    @State private var isVerifyingOtp = false
    @State private var isSaving = false
    @State private var otpSentForPhone: String?
    @State private var otpVerifiedForPhone: String?

    var body: some View {
        NavigationStack {
            ZStack {
                LinearGradient(
                    colors: [
                        Color(.systemGroupedBackground),
                        Color(.secondarySystemGroupedBackground).opacity(0.55)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .ignoresSafeArea()

                ScrollView(showsIndicators: false) {
                    VStack(spacing: 14) {
                        PaymentCardContainer {
                            VStack(alignment: .leading, spacing: 10) {
                                Label("Account Details", systemImage: "iphone.gen3.radiowaves.left.and.right")
                                    .font(.headline.weight(.semibold))
                                    .foregroundStyle(.indigo)

                                TextField("Registered Name", text: $registeredName)

                                CountrySelectionField(
                                    title: "Country",
                                    selection: $country,
                                    options: availableCountries,
                                    searchPrompt: "Search African countries",
                                    badgeProvider: { option in
                                        let isSupported = MobileMoneyCountryProfile.profile(for: option) != nil
                                        return CountryOptionBadge(
                                            title: isSupported ? "Supported" : "Not supported",
                                            tone: isSupported ? .supported : .notSupported
                                        )
                                    }
                                )
                                .onChange(of: country) { _, _ in
                                    syncCountryDerivedFields(resetNetworkWhenNeeded: true)
                                }

                                if !isCountrySupported {
                                    Text("This country is not yet supported for mobile money linking in the app. You can still select it for search, but OTP and saving are disabled until support is enabled on the backend.")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }

                                Picker("Network", selection: $network) {
                                    ForEach(availableNetworks, id: \.self) { item in
                                        Text(item).tag(item)
                                    }
                                }
                                .disabled(!isCountrySupported)

                                HStack {
                                    Text("Dial Code")
                                    Spacer()
                                    Text(normalizedDialCode)
                                        .foregroundStyle(.secondary)
                                }

                                HStack {
                                    Text("Currency")
                                    Spacer()
                                    Text(currency)
                                        .foregroundStyle(.secondary)
                                }

                                TextField("Phone Number", text: $phone)
                                    .keyboardType(.phonePad)
                                    .onChange(of: phone) { _, newValue in
                                        let digits = newValue.filter(\.isNumber)
                                        phone = normalizeNationalDigits(digits)
                                    }
                            }
                        }

                        PaymentCardContainer(background: Color.indigo.opacity(0.06)) {
                            VStack(alignment: .leading, spacing: 10) {
                                Label("Security Verification", systemImage: "lock.shield.fill")
                                    .font(.headline.weight(.semibold))
                                    .foregroundStyle(.indigo)

                                Text("Verify this phone with OTP before saving this method.")
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)

                                HStack(spacing: 8) {
                                    Button {
                                        guard isCountrySupported else {
                                            viewModel.errorMessage = "This country is not supported for mobile money linking yet."
                                            return
                                        }
                                        guard let validationError = phoneValidationError else {
                                            Task {
                                                if isSendingOtp { return }
                                                isSendingOtp = true
                                                defer { isSendingOtp = false }
                                                let result = await viewModel.requestMobileMoneyPhoneOtp(
                                                    phone: sanitizedPhone,
                                                    dialCode: normalizedDialCode
                                                )
                                                if result.success {
                                                    otpSentForPhone = fullPhone
                                                    otpVerifiedForPhone = result.alreadyVerified ? fullPhone : nil
                                                    viewModel.statusMessage = result.message
                                                } else {
                                                    viewModel.errorMessage = result.message
                                                }
                                            }
                                            return
                                        }
                                        viewModel.errorMessage = validationError
                                    } label: {
                                        if isSendingOtp {
                                            ProgressView().controlSize(.small)
                                        } else {
                                            Text(isOtpSentForCurrentPhone ? "Resend OTP" : "Send OTP")
                                        }
                                    }
                                    .buttonStyle(.bordered)
                                    .disabled(isBusy || !isCountrySupported)

                                    Button {
                                        guard isCountrySupported else {
                                            viewModel.errorMessage = "This country is not supported for mobile money linking yet."
                                            return
                                        }
                                        guard let validationError = phoneValidationError else {
                                            Task {
                                                if isVerifyingOtp { return }
                                                isVerifyingOtp = true
                                                defer { isVerifyingOtp = false }
                                                let result = await viewModel.verifyMobileMoneyPhoneOtp(
                                                    phone: sanitizedPhone,
                                                    dialCode: normalizedDialCode,
                                                    code: otpCode
                                                )
                                                if result.success {
                                                    otpSentForPhone = fullPhone
                                                    otpVerifiedForPhone = fullPhone
                                                    viewModel.statusMessage = result.message
                                                } else {
                                                    viewModel.errorMessage = result.message
                                                }
                                            }
                                            return
                                        }
                                        viewModel.errorMessage = validationError
                                    } label: {
                                        if isVerifyingOtp {
                                            ProgressView().controlSize(.small)
                                        } else {
                                            Text(isOtpVerifiedForCurrentPhone ? "Verified" : "Verify OTP")
                                        }
                                    }
                                    .buttonStyle(.borderedProminent)
                                    .tint(.indigo)
                                    .disabled(isBusy || !isCountrySupported || !isOtpSentForCurrentPhone || isOtpVerifiedForCurrentPhone || otpCode.filter(\.isNumber).count != 6)
                                }

                                TextField("OTP Code", text: $otpCode)
                                    .keyboardType(.numberPad)
                                    .onChange(of: otpCode) { _, newValue in
                                        otpCode = String(newValue.filter(\.isNumber).prefix(6))
                                    }
                                    .disabled(!isCountrySupported || !isOtpSentForCurrentPhone || isOtpVerifiedForCurrentPhone || isBusy)

                                Text(otpHelperText)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 12)
                    .padding(.bottom, 120)
                }
            }
            .navigationTitle("Add Mobile Money")
            .navigationBarTitleDisplayMode(.inline)
            .safeAreaInset(edge: .bottom) {
                PaymentCardContainer(background: Color(.secondarySystemGroupedBackground).opacity(0.55)) {
                    Button {
                        if let validationError = formValidationError {
                            viewModel.errorMessage = validationError
                            return
                        }
                        guard isCountrySupported else {
                            viewModel.errorMessage = "This country is not supported for mobile money linking yet."
                            return
                        }
                        guard isOtpVerifiedForCurrentPhone else {
                            viewModel.errorMessage = "Verify phone with OTP before saving."
                            return
                        }

                        Task {
                            isSaving = true
                            defer { isSaving = false }
                            let result = await viewModel.addMobileMoneyAccount(
                                phone: sanitizedPhone,
                                network: network,
                                registeredName: registeredName,
                                country: country,
                                dialCode: normalizedDialCode,
                                currency: currency
                            )
                            if result.success {
                                viewModel.statusMessage = result.message
                                isPresented = false
                            } else {
                                viewModel.errorMessage = result.message
                            }
                        }
                    } label: {
                        Text(isSaving ? "Saving..." : "Save Mobile Money")
                            .font(.headline.weight(.semibold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 12)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.indigo)
                    .disabled(isBusy || !isCountrySupported || !isOtpVerifiedForCurrentPhone)
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 10)
            }
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Cancel") {
                        if !isBusy {
                            isPresented = false
                        }
                    }
                }
            }
            .onAppear {
                syncCountryDerivedFields(resetNetworkWhenNeeded: true)
            }
        }
    }

    private var normalizedDialCode: String {
        let digits = dialCode.filter(\.isNumber)
        return digits.isEmpty ? "+" : "+\(digits)"
    }

    private var sanitizedPhone: String {
        viewModel.normalizedMobileMoneyNational(phone: phone, dialCode: dialCode)
    }

    private var fullPhone: String {
        viewModel.canonicalMobileMoneyOtpKey(phone: phone, dialCode: dialCode)
    }

    private var isOtpSentForCurrentPhone: Bool {
        otpSentForPhone == fullPhone
    }

    private var isOtpVerifiedForCurrentPhone: Bool {
        otpVerifiedForPhone == fullPhone
    }

    private var isBusy: Bool {
        viewModel.isWorking || isSendingOtp || isVerifyingOtp || isSaving
    }

    private var availableCountries: [String] {
        MobileMoneyCountryProfile.allAfricanCountries
    }

    private var selectedCountryProfile: MobileMoneyCountryProfile {
        MobileMoneyCountryProfile
            .profile(for: country) ?? MobileMoneyCountryProfile.africanDefaults[0]
    }

    private var isCountrySupported: Bool {
        MobileMoneyCountryProfile.profile(for: country) != nil
    }

    private var availableNetworks: [String] {
        selectedCountryProfile.networks
    }

    private var phoneValidationError: String? {
        if sanitizedPhone.isEmpty { return "Phone number is required." }
        if sanitizedPhone.count < 8 { return "Phone number is too short." }
        if sanitizedPhone.count > 15 { return "Phone number is too long." }
        return nil
    }

    private var formValidationError: String? {
        if let phoneValidationError {
            return phoneValidationError
        }
        if network.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return "Network is required."
        }
        if registeredName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return "Registered name is required."
        }
        return nil
    }

    private var otpHelperText: String {
        if isOtpVerifiedForCurrentPhone {
            return "Phone number verified. You can now save this method."
        }
        if isOtpSentForCurrentPhone {
            return "Enter the 6-digit code sent to this phone."
        }
        return "Tap Send OTP first."
    }

    private func syncCountryDerivedFields(resetNetworkWhenNeeded: Bool) {
        guard let profile = MobileMoneyCountryProfile.profile(for: country) else {
            // Unsupported corridors can still be searchable. Keep safe placeholders.
            dialCode = dialCode.isEmpty ? "+" : dialCode
            currency = currency.isEmpty ? "USD" : currency
            network = "Mobile Money"
            return
        }

        dialCode = profile.dialCode
        currency = profile.currency

        if resetNetworkWhenNeeded || !profile.networks.contains(network) {
            network = profile.networks.first ?? "Mobile Money"
        }
    }

    /// If user pastes an E.164 number (including country code), strip the dial digits
    /// so we only store the national portion alongside the selected dialCode.
    private func normalizeNationalDigits(_ digitsOnly: String) -> String {
        let dialDigits = normalizedDialCode.filter(\.isNumber)
        guard !dialDigits.isEmpty else { return digitsOnly }
        if digitsOnly.hasPrefix(dialDigits) {
            let remainder = String(digitsOnly.dropFirst(dialDigits.count))
            return remainder
        }
        return digitsOnly
    }
}
