import SwiftUI

struct PaymentMethodsView: View {
    let user: AppSessionUser
    @StateObject private var viewModel = PaymentMethodsViewModel()

    @State private var showAddOptions = false
    @State private var showAddCardSheet = false
    @State private var showAddBankSheet = false
    @State private var showAddMobileMoneySheet = false

    @Environment(\.openURL) private var openURL

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                dashboardHomeCard

                payoutSetupCard

                if hasCardRelinkRequirement {
                    relinkWarningCard
                }

                methodsSection(
                    title: "Cards",
                    methods: viewModel.cardMethods,
                    icon: "creditcard.fill"
                )

                methodsSection(
                    title: "Bank Accounts",
                    methods: viewModel.bankMethods,
                    icon: "building.columns.fill"
                )

                methodsSection(
                    title: "Mobile Money (Internal Transfers)",
                    methods: viewModel.mobileMoneyMethods,
                    icon: "iphone.gen3.radiowaves.left.and.right"
                )
            }
            .padding(16)
        }
        .background(Color(.systemGroupedBackground))
        .navigationTitle("Payment Methods")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    showAddOptions = true
                } label: {
                    Image(systemName: "plus.circle.fill")
                }
            }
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
    private var dashboardHomeCard: some View {
        PaymentCardContainer {
            VStack(alignment: .leading, spacing: 12) {
                Text("Dashboard")
                    .font(.headline)

                Text("Manage cards, bank accounts, and mobile money from one place.")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                HStack(spacing: 8) {
                    dashboardMetric(value: "\(viewModel.cardMethods.count)", label: "Cards")
                    dashboardMetric(value: "\(viewModel.bankMethods.count)", label: "Banks")
                    dashboardMetric(value: "\(viewModel.mobileMoneyMethods.count)", label: "Mobile")
                }

                Text("Quick Add")
                    .font(.headline.weight(.bold))
                    .foregroundStyle(.primary)

                HStack(spacing: 10) {
                    quickAddTile(title: "Card", icon: "creditcard.fill") {
                        showAddCardSheet = true
                    }
                    quickAddTile(title: "Bank", icon: "building.columns.fill") {
                        showAddBankSheet = true
                    }
                    quickAddTile(title: "Mobile", icon: "iphone.gen3.radiowaves.left.and.right") {
                        showAddMobileMoneySheet = true
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var payoutSetupCard: some View {
        PaymentCardContainer {
            VStack(alignment: .leading, spacing: 10) {
                Text("Payout Setup")
                    .font(.headline)
                Text("Complete setup to receive wallet-to-card and wallet-to-bank payouts.")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                if let payout = viewModel.payoutStatus {
                    statusRow("Has account", payout.hasAccount)
                    statusRow("Details submitted", payout.detailsSubmitted)
                    statusRow("Payouts enabled", payout.payoutsEnabled)
                    statusRow("Charges enabled", payout.chargesEnabled)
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
    private var relinkWarningCard: some View {
        PaymentCardContainer {
            VStack(alignment: .leading, spacing: 8) {
                Text("Action required")
                    .font(.headline)
                    .foregroundStyle(.red)
                Text("One or more cards require re-linking before instant charges can be used.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Button("Re-link Card") {
                    showAddCardSheet = true
                }
                .buttonStyle(.borderedProminent)
            }
        }
    }

    @ViewBuilder
    private func methodsSection(title: String, methods: [PaymentMethodRecord], icon: String) -> some View {
        PaymentCardContainer {
            VStack(alignment: .leading, spacing: 10) {
                Label(title, systemImage: icon)
                    .font(.headline)

                if methods.isEmpty {
                    Text("No \(title.lowercased()) found.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(Array(methods.enumerated()), id: \.offset) { index, method in
                        methodRow(method)
                        if index < methods.count - 1 {
                            Divider()
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func methodRow(_ method: PaymentMethodRecord) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(viewModel.displayName(method))
                            .font(.subheadline.weight(.semibold))
                        if viewModel.isDefault(method) {
                            Text("Default")
                                .font(.caption2.weight(.bold))
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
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
            Text(value ? "Yes" : "No")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(value ? .green : .secondary)
        }
    }

    private func normalizedType(_ method: PaymentMethodRecord) -> String {
        (method.type ?? "").trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
    }

    private var hasCardRelinkRequirement: Bool {
        viewModel.cardMethods.contains { $0.requiresRelinkForCharges == true }
    }

    @ViewBuilder
    private func dashboardMetric(value: String, label: String) -> some View {
        VStack(spacing: 3) {
            Text(value)
                .font(.subheadline.weight(.bold))
                .foregroundStyle(.primary)
            Text(label)
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: 12)
                .fill(Color(.tertiarySystemGroupedBackground))
        )
    }

    @ViewBuilder
    private func quickAddTile(title: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 8) {
                Image(systemName: icon)
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(.blue)
                    .frame(width: 32, height: 32)
                    .background(
                        Circle()
                            .fill(Color.blue.opacity(0.14))
                    )
                Text(title)
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(.primary)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 12)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Color(.tertiarySystemGroupedBackground))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(Color.blue.opacity(0.14), lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
    }

}

private struct PaymentCardContainer<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        VStack { content }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(15)
            .background(Color(.secondarySystemBackground))
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .stroke(Color.black.opacity(0.04), lineWidth: 1)
            )
            .shadow(color: Color.black.opacity(0.05), radius: 8, y: 4)
    }
}

private struct AddCardSheet: View {
    @ObservedObject var viewModel: PaymentMethodsViewModel
    @Binding var isPresented: Bool

    @State private var name = ""
    @State private var number = ""
    @State private var expiry = ""

    var body: some View {
        NavigationStack {
            Form {
                TextField("Cardholder Name", text: $name)
                TextField("Card Number", text: $number)
                    .keyboardType(.numberPad)
                TextField("Expiry (MM/YY)", text: $expiry)
                    .keyboardType(.numbersAndPunctuation)
            }
            .navigationTitle("Add Card")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Cancel") { isPresented = false }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Save") {
                        Task {
                            let result = await viewModel.addCard(name: name, number: number, expiry: expiry)
                            if result.success {
                                viewModel.statusMessage = result.message
                                isPresented = false
                            } else {
                                viewModel.errorMessage = result.message
                            }
                        }
                    }
                    .disabled(viewModel.isWorking)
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
    @State private var accountNumber = ""

    var body: some View {
        NavigationStack {
            Form {
                TextField("Bank Name", text: $bankName)
                TextField("Account Holder", text: $accountHolder)
                TextField("Account Number", text: $accountNumber)
                    .keyboardType(.numberPad)
            }
            .navigationTitle("Add Bank")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Cancel") { isPresented = false }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Save") {
                        Task {
                            let result = await viewModel.addBankAccount(
                                bankName: bankName,
                                accountHolderName: accountHolder,
                                accountNumber: accountNumber
                            )
                            if result.success {
                                viewModel.statusMessage = result.message
                                isPresented = false
                            } else {
                                viewModel.errorMessage = result.message
                            }
                        }
                    }
                    .disabled(viewModel.isWorking)
                }
            }
        }
    }
}

private struct AddMobileMoneySheet: View {
    private struct CountryOption: Identifiable {
        var id: String { name }
        let name: String
        let dialCode: String
        let currency: String
        let networks: [String]
    }

    private static let countryOptions: [CountryOption] = [
        .init(name: "United States", dialCode: "+1", currency: "USD", networks: ["AT&T", "T-Mobile", "Verizon"]),
        .init(name: "Ghana", dialCode: "+233", currency: "GHS", networks: ["MTN", "Telecel Cash", "AirtelTigo"]),
        .init(name: "Nigeria", dialCode: "+234", currency: "NGN", networks: ["MTN", "Airtel", "Glo", "9mobile"]),
        .init(name: "Kenya", dialCode: "+254", currency: "KES", networks: ["M-PESA", "Airtel Money"]),
        .init(name: "Uganda", dialCode: "+256", currency: "UGX", networks: ["MTN MoMo", "Airtel Money"]),
        .init(name: "Tanzania", dialCode: "+255", currency: "TZS", networks: ["M-Pesa", "Airtel Money", "Tigo Pesa", "Halopesa"]),
        .init(name: "Rwanda", dialCode: "+250", currency: "RWF", networks: ["MTN MoMo", "Airtel Money"]),
        .init(name: "South Africa", dialCode: "+27", currency: "ZAR", networks: ["MTN MoMo", "Vodacom", "Airtel Money"]),
        .init(name: "United Kingdom", dialCode: "+44", currency: "GBP", networks: ["Vodafone", "EE", "O2"]),
        .init(name: "Canada", dialCode: "+1", currency: "CAD", networks: ["Rogers", "Bell", "Telus"])
    ]

    @ObservedObject var viewModel: PaymentMethodsViewModel
    @Binding var isPresented: Bool

    @State private var localPhoneNumber = ""
    @State private var network = "AT&T"
    @State private var registeredName = ""
    @State private var country = "United States"
    @State private var dialCode = "+1"
    @State private var currency = "USD"
    @State private var showCountrySearch = false
    @State private var showNetworkSearch = false
    @State private var countrySearchText = ""
    @State private var networkSearchText = ""
    @State private var otpCode = ""
    @State private var otpSentForPhone = ""
    @State private var otpVerifiedForPhone = ""
    @State private var isSendingOtp = false
    @State private var isVerifyingOtp = false
    @State private var isSaving = false
    @State private var otpStatusMessage: String?
    @State private var otpErrorMessage: String?
    @State private var otpMaskedPhone: String?
    @State private var otpCooldownSeconds: Int?
    @State private var otpExpiresInSeconds: Int?

    var body: some View {
        NavigationStack {
            Form {
                Section("Country & Currency") {
                    Button {
                        showCountrySearch = true
                    } label: {
                        HStack {
                            Label("Search Country", systemImage: "magnifyingglass")
                            Spacer()
                            Text(country)
                                .foregroundStyle(.secondary)
                        }
                    }

                    LabeledContent("Currency", value: currency.uppercased())
                    LabeledContent("Dial Code", value: dialCode)
                }

                Section("Mobile Number") {
                    HStack(spacing: 10) {
                        Text(dialCode)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.primary)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 8)
                            .background(
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .fill(Color(.tertiarySystemBackground))
                            )

                        TextField("Enter phone number without country code", text: $localPhoneNumber)
                            .keyboardType(.numberPad)
                    }

                    Text("The selected dial code is applied automatically.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Section("Phone Verification") {
                    Button {
                        Task { await sendOtpCode() }
                    } label: {
                        HStack {
                            if isSendingOtp {
                                ProgressView()
                                    .controlSize(.small)
                            }
                            Text(otpSent ? "Resend Code" : "Send Code")
                            Spacer()
                            if otpVerified {
                                Image(systemName: "checkmark.seal.fill")
                                    .foregroundStyle(.green)
                            }
                        }
                    }
                    .disabled(!canRequestOtp || isSendingOtp || isVerifyingOtp || isSaving || viewModel.isWorking)

                    if otpSent && !otpVerified {
                        TextField("Enter verification code", text: $otpCode)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .keyboardType(.numberPad)

                        Button {
                            Task { await verifyOtpCode() }
                        } label: {
                            HStack {
                                if isVerifyingOtp {
                                    ProgressView()
                                        .controlSize(.small)
                                }
                                Text("Verify Code")
                            }
                        }
                        .disabled(otpCode.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isVerifyingOtp || isSaving || viewModel.isWorking)
                    }

                    if let otpMaskedPhone, !otpMaskedPhone.isEmpty, otpSent {
                        Text("Code sent to \(otpMaskedPhone)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }

                    if let otpCooldownSeconds, otpCooldownSeconds > 0, otpSent, !otpVerified {
                        Text("You can request another code in \(otpCooldownSeconds)s.")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }

                    if let otpExpiresInSeconds, otpExpiresInSeconds > 0, otpSent, !otpVerified {
                        Text("Code expires in \(otpExpiresInSeconds)s.")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }

                    if let otpStatusMessage, !otpStatusMessage.isEmpty {
                        Text(otpStatusMessage)
                            .font(.caption)
                            .foregroundStyle(.green)
                    }

                    if let otpErrorMessage, !otpErrorMessage.isEmpty {
                        Text(otpErrorMessage)
                            .font(.caption)
                            .foregroundStyle(.red)
                    }

                    Text("OTP verifies phone ownership before saving this method.")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }

                Section("Network") {
                    Button {
                        showNetworkSearch = true
                    } label: {
                        HStack {
                            Label("Select Network", systemImage: "dot.radiowaves.left.and.right")
                            Spacer()
                            Text(network)
                                .foregroundStyle(.secondary)
                        }
                    }
                }

                Section("Beneficiary Details") {
                    TextField("Beneficiary Full Names", text: $registeredName)
                        .textInputAutocapitalization(.words)

                    Text("Enter names exactly as registered with the mobile money provider.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Section("Internal Transfers") {
                    Text("Mobile money is configured for internal transfers.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    Text("Transfer eligibility still depends on provider/deposit verification (`phoneOwnershipVerified`).")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle("Add Mobile Money")
            .onAppear {
                guard let selectedCountry = selectedCountryOption else { return }
                applyCountrySelection(selectedCountry)
            }
            .onChange(of: fullPhone) { _, _ in
                otpStatusMessage = nil
                otpErrorMessage = nil
                otpCode = ""
            }
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Cancel") { isPresented = false }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Save") {
                        Task {
                            isSaving = true
                            defer { isSaving = false }
                            let phone = composedPhoneNumber
                            let result = await viewModel.addMobileMoneyAccount(
                                phone: phone,
                                network: network,
                                registeredName: registeredName.trimmingCharacters(in: .whitespacesAndNewlines),
                                country: country,
                                dialCode: dialCode,
                                currency: currency
                            )
                            if result.success {
                                viewModel.statusMessage = result.message
                                isPresented = false
                            } else {
                                viewModel.errorMessage = result.message
                            }
                        }
                    }
                    .disabled(viewModel.isWorking || isSendingOtp || isVerifyingOtp || isSaving || !canSave || !otpVerified)
                }
            }
            .sheet(isPresented: $showCountrySearch) {
                NavigationStack {
                    List(filteredCountryOptions) { option in
                        Button {
                            applyCountrySelection(option)
                            showCountrySearch = false
                        } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(option.name)
                                        .foregroundStyle(.primary)
                                    Text("\(option.dialCode) • \(option.currency)")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                if option.name == country {
                                    Image(systemName: "checkmark.circle.fill")
                                        .foregroundStyle(.green)
                                }
                            }
                        }
                    }
                    .searchable(text: $countrySearchText, prompt: "Search country")
                    .navigationTitle("Select Country")
                    .toolbar {
                        ToolbarItem(placement: .topBarTrailing) {
                            Button("Done") { showCountrySearch = false }
                        }
                    }
                }
            }
            .sheet(isPresented: $showNetworkSearch) {
                NavigationStack {
                    List(filteredNetworkOptions, id: \.self) { option in
                        Button {
                            network = option
                            showNetworkSearch = false
                        } label: {
                            HStack {
                                Text(option)
                                    .foregroundStyle(.primary)
                                Spacer()
                                if option == network {
                                    Image(systemName: "checkmark.circle.fill")
                                        .foregroundStyle(.green)
                                }
                            }
                        }
                    }
                    .searchable(text: $networkSearchText, prompt: "Search network")
                    .navigationTitle("Select Network")
                    .toolbar {
                        ToolbarItem(placement: .topBarTrailing) {
                            Button("Done") { showNetworkSearch = false }
                        }
                    }
                }
            }
        }
    }

    private var selectedCountryOption: CountryOption? {
        Self.countryOptions.first { $0.name == country }
    }

    private var filteredCountryOptions: [CountryOption] {
        let query = countrySearchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !query.isEmpty else { return Self.countryOptions }
        return Self.countryOptions.filter { option in
            option.name.lowercased().contains(query)
            || option.currency.lowercased().contains(query)
            || option.dialCode.lowercased().contains(query)
        }
    }

    private var filteredNetworkOptions: [String] {
        let query = networkSearchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let options = selectedCountryOption?.networks ?? []
        guard !query.isEmpty else { return options }
        return options.filter { $0.lowercased().contains(query) }
    }

    private var composedPhoneNumber: String {
        let digits = localPhoneNumber.filter(\.isNumber)
        return digits.isEmpty ? "" : "\(dialCode)\(digits)"
    }

    private var fullPhone: String {
        composedPhoneNumber
    }

    private var otpSent: Bool {
        !fullPhone.isEmpty && otpSentForPhone == fullPhone
    }

    private var otpVerified: Bool {
        !fullPhone.isEmpty && otpVerifiedForPhone == fullPhone
    }

    private var canRequestOtp: Bool {
        !localPhoneNumber.filter(\.isNumber).isEmpty
            && !dialCode.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var canSave: Bool {
        let trimmedName = registeredName.trimmingCharacters(in: .whitespacesAndNewlines)
        let nameParts = trimmedName.split(separator: " ").filter { !$0.isEmpty }
        return !composedPhoneNumber.isEmpty
            && !network.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && nameParts.count >= 2
            && !country.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !currency.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private func applyCountrySelection(_ option: CountryOption) {
        country = option.name
        dialCode = option.dialCode
        currency = option.currency
        if !option.networks.contains(network) {
            network = option.networks.first ?? "Mobile Money"
        }
    }

    private func sendOtpCode() async {
        let localDigits = localPhoneNumber.filter(\.isNumber)
        let normalizedDialCode = dialCode.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !localDigits.isEmpty, !normalizedDialCode.isEmpty else {
            otpErrorMessage = "Enter a valid phone number first."
            otpStatusMessage = nil
            return
        }

        otpErrorMessage = nil
        otpStatusMessage = nil
        isSendingOtp = true
        defer { isSendingOtp = false }

        let result = await viewModel.requestMobileMoneyPhoneOtp(
            phoneNumber: localDigits,
            dialCode: normalizedDialCode
        )
        if let response = result.response {
            otpSentForPhone = fullPhone
            otpMaskedPhone = response.maskedPhone
            otpCooldownSeconds = response.cooldownSeconds
            otpExpiresInSeconds = response.expiresInSeconds

            if response.alreadyVerified {
                otpVerifiedForPhone = fullPhone
                otpStatusMessage = "This phone is already verified."
                otpErrorMessage = nil
                otpCode = ""
            } else if response.success {
                otpStatusMessage = "Verification code sent."
                otpErrorMessage = nil
            } else {
                otpErrorMessage = "Could not send verification code. Please try again."
                otpStatusMessage = nil
            }
        } else if let message = result.errorMessage {
            otpErrorMessage = message
            otpStatusMessage = nil
        } else {
            otpErrorMessage = "Could not send verification code. Please try again."
            otpStatusMessage = nil
        }
    }

    private func verifyOtpCode() async {
        let localDigits = localPhoneNumber.filter(\.isNumber)
        let normalizedDialCode = dialCode.trimmingCharacters(in: .whitespacesAndNewlines)
        let normalizedCode = otpCode.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !localDigits.isEmpty, !normalizedDialCode.isEmpty else {
            otpErrorMessage = "Enter a valid phone number first."
            otpStatusMessage = nil
            return
        }
        guard !normalizedCode.isEmpty else {
            otpErrorMessage = "Enter the verification code."
            otpStatusMessage = nil
            return
        }

        otpErrorMessage = nil
        otpStatusMessage = nil
        isVerifyingOtp = true
        defer { isVerifyingOtp = false }

        let result = await viewModel.verifyMobileMoneyPhoneOtp(
            phoneNumber: localDigits,
            dialCode: normalizedDialCode,
            code: normalizedCode
        )
        if let response = result.response {
            if response.success || response.alreadyVerified {
                otpVerifiedForPhone = fullPhone
                otpStatusMessage = "Phone verification completed."
                otpErrorMessage = nil
                otpCode = ""
            } else {
                otpErrorMessage = "Code verification failed. Please try again."
                otpStatusMessage = nil
            }
        } else if let message = result.errorMessage {
            otpErrorMessage = message
            otpStatusMessage = nil
        } else {
            otpErrorMessage = "Code verification failed. Please try again."
            otpStatusMessage = nil
        }
    }
}
