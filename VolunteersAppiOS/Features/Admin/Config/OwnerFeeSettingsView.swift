import SwiftUI

struct OwnerFeeSettingsView: View {
    private enum PreviewRoute: String, CaseIterable, Identifiable {
        case bank
        case swiftBank
        case mobileMoney

        var id: String { rawValue }

        var title: String {
            switch self {
            case .bank: return "Bank"
            case .swiftBank: return "SWIFT"
            case .mobileMoney: return "Mobile Money"
            }
        }

        var icon: String {
            switch self {
            case .bank: return "building.columns.fill"
            case .swiftBank: return "globe.americas.fill"
            case .mobileMoney: return "wave.3.right.circle.fill"
            }
        }

        var countries: [String] {
            switch self {
            case .bank: return OwnerFeeSettingsViewModel.remittanceBankCountries
            case .swiftBank: return ["SWIFT Default"]
            case .mobileMoney: return OwnerFeeSettingsViewModel.remittanceMobileMoneyCountries
            }
        }
    }

    @StateObject private var viewModel = OwnerFeeSettingsViewModel()
    @State private var previewRoute: PreviewRoute = .bank
    @State private var previewCountry = OwnerFeeSettingsViewModel.remittanceBankCountries.first ?? "Kenya"

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                heroCard

                AdminRoleResponsibilitiesCard(
                    screenKey: AdminRoleResponsibilitiesScreenKey.FEE_SETTINGS,
                    fallbackGuide: AdminRoleResponsibilitiesGuide(
                        roleTitle: "Pricing Configuration Admin",
                        mission: "Set fee controls that balance growth, trust, and margin.",
                        responsibilities: [
                            "Update fees only after policy and financial impact review.",
                            "Keep values non-negative and within approved ranges.",
                            "Coordinate fee updates with support and release notes.",
                            "Monitor post-change effects on disputes and conversion."
                        ],
                        escalationRule: "Escalate emergency pricing rollback requests to owner."
                    )
                )

                if let error = viewModel.errorMessage, !error.isEmpty {
                    banner(tone: .error, message: error)
                } else if let validation = viewModel.validationMessage, !validation.isEmpty {
                    banner(tone: .warning, message: validation)
                } else if viewModel.hasMissingFields {
                    banner(
                        tone: .warning,
                        message: "Missing saved fee keys: \(viewModel.missingFieldLabels.joined(separator: ", ")). Save once to backfill them."
                    )
                } else if let status = viewModel.statusMessage, !status.isEmpty {
                    banner(tone: .success, message: status)
                }

                feesCard

                actionsCard

                if viewModel.hasUnsavedChanges {
                    banner(tone: .neutral, message: "You have unsaved changes.")
                }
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
        .navigationTitle("Fee Settings")
        .navigationBarTitleDisplayMode(.inline)
        .task { await viewModel.refresh() }
        .refreshable { await viewModel.refresh() }
        .onChange(of: previewRoute) { route in
            let availableCountries = route.countries
            if !availableCountries.contains(previewCountry) {
                previewCountry = availableCountries.first ?? previewCountry
            }
        }
    }

    private enum BannerTone {
        case success
        case warning
        case error
        case neutral

        var icon: String {
            switch self {
            case .success: return "checkmark.seal.fill"
            case .warning: return "exclamationmark.triangle.fill"
            case .error: return "xmark.octagon.fill"
            case .neutral: return "info.circle.fill"
            }
        }

        var accent: Color {
            switch self {
            case .success: return .green
            case .warning: return .orange
            case .error: return .red
            case .neutral: return .blue
            }
        }

        var fill: Color { accent.opacity(0.10) }
        var stroke: Color { accent.opacity(0.20) }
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
    }

    @ViewBuilder
    private var heroCard: some View {
        card(tint: .purple) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: "slider.horizontal.3")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(.purple)
                    .frame(width: 48, height: 48)
                    .background(Circle().fill(Color.purple.opacity(0.14)))
                VStack(alignment: .leading, spacing: 6) {
                    Text("Owner fee console")
                        .font(.headline.weight(.semibold))
                    Text("Tune launch pricing, FX margins, and corridor fee guides. Changes apply to new operations after you save.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    @ViewBuilder
    private var feesCard: some View {
        card(tint: .purple) {
            Text("Fee configuration")
                .font(.title3.weight(.semibold))

            remittanceOverviewStrip
            remittancePreviewCard

            feeSubsection(title: "Fixed fees (USD)", caption: "Set a fee to 0 while testing. Saved amounts apply only to new Blind Date and sponsored campaign operations.") {
                numberField("Blind date fee", text: $viewModel.blindDateFeeUsd, icon: "ticket.fill")
                    .keyboardType(.decimalPad)
                numberField("Agent authorization fee", text: $viewModel.agentAuthorizationFeeUsd, icon: "person.badge.key.fill")
                    .keyboardType(.decimalPad)
                numberField("Sponsored ad listing fee", text: $viewModel.adPostFeeUsd, icon: "megaphone.fill")
                    .keyboardType(.decimalPad)
            }

            feeSubsection(title: "FX & deposits", caption: "Rates from 0 to 1 (for example 0.05 = 5%).") {
                numberField("Forex profit margin", text: $viewModel.forexProfitMargin, icon: "percent")
                    .keyboardType(.decimalPad)
                numberField("Legacy Stripe top-up FX margin", text: $viewModel.stripeForexDepositProfitMargin, icon: "creditcard.fill")
                    .keyboardType(.decimalPad)
                numberField("Mobile money hidden fee rate", text: $viewModel.mobileMoneyHiddenFeeRate, icon: "wave.3.right")
                    .keyboardType(.decimalPad)
            }

            feeSubsection(
                title: "Stripe card transaction fee",
                caption: "Applied to every card-funded Send Money transfer. This is separate from FX margins and payout-provider charges; customers see one combined transfer fee."
            ) {
                numberField("Stripe card transaction fee rate", text: $viewModel.stripeTransactionOwnerFeeRate, icon: "creditcard.and.123")
                    .keyboardType(.decimalPad)
            }

            feeSubsection(
                title: "Provider transfer fees (USD)",
                caption: "Partner costs for each payout route. Confirmed local-bank fees remain fixed by corridor; pure USD SWIFT routes use the agreed percentage below. Provider costs are never platform revenue."
            ) {
                numberField("Default bank provider fee", text: $viewModel.remittanceDefaultBankFeeUsd, icon: "building.columns")
                    .keyboardType(.decimalPad)
                numberField("Default mobile money provider fee", text: $viewModel.remittanceDefaultMobileMoneyFeeUsd, icon: "iphone")
                    .keyboardType(.decimalPad)
                numberField("Default SWIFT provider fee", text: $viewModel.remittanceDefaultSwiftProviderFeeUsd, icon: "globe.americas")
                    .keyboardType(.decimalPad)
                numberField("SWIFT provider fee rate", text: $viewModel.remittanceSwiftProviderFeeRate, icon: "percent")
                    .keyboardType(.decimalPad)

                countryFeeGroup(
                    title: "Bank provider routes",
                    countries: OwnerFeeSettingsViewModel.remittanceBankCountries
                ) { country in
                    countryFeeField(
                        country,
                        text: Binding(
                            get: { viewModel.bankFeeText(for: country) },
                            set: { viewModel.setBankFeeText($0, for: country) }
                        ),
                        icon: "building.columns.fill"
                    )
                }

                countryFeeGroup(
                    title: "Mobile money provider routes",
                    countries: OwnerFeeSettingsViewModel.remittanceMobileMoneyCountries
                ) { country in
                    countryFeeField(
                        country,
                        text: Binding(
                            get: { viewModel.mobileMoneyFeeText(for: country) },
                            set: { viewModel.setMobileMoneyFeeText($0, for: country) }
                        ),
                        icon: "wave.3.right.circle.fill"
                    )
                }
            }

            feeSubsection(
                title: "Your corridor top-up (USD)",
                caption: "This is your adjustable add-on above the partner cost. It is the only portion from these route fees counted as platform revenue after final delivery."
            ) {
                numberField("Default bank top-up", text: $viewModel.remittanceDefaultBankTopUpUsd, icon: "plus.circle")
                    .keyboardType(.decimalPad)
                numberField("Default mobile money top-up", text: $viewModel.remittanceDefaultMobileMoneyTopUpUsd, icon: "plus.circle.fill")
                    .keyboardType(.decimalPad)
                numberField("Default SWIFT fixed top-up", text: $viewModel.remittanceDefaultSwiftTopUpUsd, icon: "plus.circle")
                    .keyboardType(.decimalPad)
                numberField("SWIFT top-up rate", text: $viewModel.remittanceSwiftTopUpRate, icon: "percent")
                    .keyboardType(.decimalPad)

                countryFeeGroup(
                    title: "Bank top-up routes",
                    countries: OwnerFeeSettingsViewModel.remittanceBankCountries
                ) { country in
                    countryFeeField(
                        country,
                        text: Binding(
                            get: { viewModel.bankTopUpText(for: country) },
                            set: { viewModel.setBankTopUpText($0, for: country) }
                        ),
                        icon: "plus.circle"
                    )
                }

                countryFeeGroup(
                    title: "Mobile money top-up routes",
                    countries: OwnerFeeSettingsViewModel.remittanceMobileMoneyCountries
                ) { country in
                    countryFeeField(
                        country,
                        text: Binding(
                            get: { viewModel.mobileMoneyTopUpText(for: country) },
                            set: { viewModel.setMobileMoneyTopUpText($0, for: country) }
                        ),
                        icon: "plus.circle.fill"
                    )
                }
            }

            feeSubsection(
                title: "Live transfer corridor FX margins",
                caption: "Optional overrides for provider-backed send-money routes. Leave a corridor blank to inherit the global forex profit margin above."
            ) {
                numberField("SWIFT FX margin", text: $viewModel.remittanceSwiftFxMargin, icon: "globe.americas")
                    .keyboardType(.decimalPad)

                countryFeeGroup(
                    title: "Bank payout FX overrides",
                    countries: OwnerFeeSettingsViewModel.remittanceBankCountries
                ) { country in
                    countryFeeField(
                        country,
                        text: Binding(
                            get: { viewModel.bankFxMarginText(for: country) },
                            set: { viewModel.setBankFxMarginText($0, for: country) }
                        ),
                        icon: "percent",
                        placeholder: viewModel.corridorFxMarginPlaceholder
                    )
                }

                countryFeeGroup(
                    title: "Mobile money FX overrides",
                    countries: OwnerFeeSettingsViewModel.remittanceMobileMoneyCountries
                ) { country in
                    countryFeeField(
                        country,
                        text: Binding(
                            get: { viewModel.mobileMoneyFxMarginText(for: country) },
                            set: { viewModel.setMobileMoneyFxMarginText($0, for: country) }
                        ),
                        icon: "percent",
                        placeholder: viewModel.corridorFxMarginPlaceholder
                    )
                }
            }

            feeSubsection(title: "Commerce & payouts", caption: "Platform share on tickets, marketplace, garage sales, and cross-currency payouts.") {
                numberField("Event ticket owner fee rate", text: $viewModel.eventTicketOwnerFeeRate, icon: "ticket")
                    .keyboardType(.decimalPad)
                numberField("Marketplace platinum fee rate", text: $viewModel.marketplacePlatinumFeeRate, icon: "cart.fill")
                    .keyboardType(.decimalPad)
                numberField("Garage sale fee rate", text: $viewModel.garageSaleFeeRate, icon: "shippingbox.fill")
                    .keyboardType(.decimalPad)
                numberField("Wallet external currency change rate", text: $viewModel.walletExternalCurrencyChangeFeeRate, icon: "arrow.left.arrow.right.circle")
                    .keyboardType(.decimalPad)
            }

            feeSubsection(title: "Agent cash-out split", caption: "Split the cash-out fee between the agent and the platform. These two values must add up to 1.0.") {
                numberField("Agent share rate", text: $viewModel.agentCashoutAgentShareRate, icon: "person.fill.checkmark")
                    .keyboardType(.decimalPad)
                numberField("Owner share rate", text: $viewModel.agentCashoutOwnerShareRate, icon: "building.columns.fill")
                    .keyboardType(.decimalPad)
            }

            Text("Use decimal values such as 0.05 for 5%.")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
    }

    @ViewBuilder
    private var remittanceOverviewStrip: some View {
        HStack(spacing: 10) {
            compactMetricCard(
                title: "Bank Corridors",
                value: "\(OwnerFeeSettingsViewModel.remittanceBankCountries.count)",
                subtitle: "Total fee $\(combinedDefaultFeeLabel(baseText: viewModel.remittanceDefaultBankFeeUsd, topUpText: viewModel.remittanceDefaultBankTopUpUsd))",
                tint: .blue
            )
            compactMetricCard(
                title: "Mobile Corridors",
                value: "\(OwnerFeeSettingsViewModel.remittanceMobileMoneyCountries.count)",
                subtitle: "Total fee $\(combinedDefaultFeeLabel(baseText: viewModel.remittanceDefaultMobileMoneyFeeUsd, topUpText: viewModel.remittanceDefaultMobileMoneyTopUpUsd))",
                tint: .green
            )
            compactMetricCard(
                title: "SWIFT Default",
                value: "Future",
                subtitle: swiftDefaultFeeSubtitle(),
                tint: .indigo
            )
        }
    }

    @ViewBuilder
    private var remittancePreviewCard: some View {
        feeSubsection(
            title: "Transaction breakdown preview",
            caption: "Use this to sanity-check launch pricing before you save. This is an internal estimate preview, not a live customer quote."
        ) {
            VStack(alignment: .leading, spacing: 12) {
                Picker("Preview route", selection: $previewRoute) {
                    ForEach(PreviewRoute.allCases) { route in
                        Text(route.title).tag(route)
                    }
                }
                .pickerStyle(.segmented)

                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Destination corridor")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)

                        Menu {
                            ForEach(previewRoute.countries, id: \.self) { country in
                                Button(country) {
                                    previewCountry = country
                                }
                            }
                        } label: {
                            HStack {
                                Label(previewCountry, systemImage: previewRoute.icon)
                                    .font(.subheadline.weight(.semibold))
                                Spacer()
                                Image(systemName: "chevron.down")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.secondary)
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 10)
                            .background(Color(.tertiarySystemBackground))
                            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        }
                    }

                    numberField("Sample send amount", text: $viewModel.remittancePreviewAmountUsd, icon: "dollarsign.circle.fill")
                        .keyboardType(.decimalPad)
                }

                if let preview = viewModel.remittanceGuidePreview(
                    amountText: viewModel.remittancePreviewAmountUsd,
                    country: previewCountry,
                    usesMobileMoney: previewRoute == .mobileMoney,
                    usesSwift: previewRoute == .swiftBank
                ) {
                    VStack(spacing: 8) {
                        previewRow(label: "Send amount", value: String(format: "USD %.2f", preview.amountUsd))
                        previewRow(
                            label: preview.usesCorridorSpecificFxMargin ? "FX margin override" : "FX margin (global)",
                            value: String(format: "%.2f%%  •  USD %.2f", preview.fxMarginRate * 100, preview.fxMarginAmountUsd)
                        )
                        if preview.isSwiftRoute {
                            previewRow(label: "Partner fixed fee", value: String(format: "USD %.2f", preview.fixedProviderFeeUsd))
                            previewRow(label: "Partner rate fee", value: String(format: "USD %.2f", preview.providerRateFeeUsd))
                        }
                        previewRow(label: "Partner total", value: String(format: "USD %.2f", preview.providerFeeUsd))
                        if preview.isSwiftRoute {
                            previewRow(label: "Your fixed top-up", value: String(format: "USD %.2f", preview.fixedTopUpFeeUsd))
                            previewRow(
                                label: "Your rate top-up",
                                value: String(format: "%.2f%%  •  USD %.2f", preview.topUpRate * 100, preview.rateTopUpFeeUsd)
                            )
                        } else {
                            previewRow(label: "Your top-up", value: String(format: "USD %.2f", preview.topUpFeeUsd))
                        }
                        previewRow(label: "Total customer fee", value: String(format: "USD %.2f", preview.totalTransferFeeUsd))
                        previewRow(label: "Total debit", value: String(format: "USD %.2f", preview.totalDebitUsd))
                        previewRow(
                            label: "Projected platform take",
                            value: String(format: "USD %.2f", preview.totalEstimatedPlatformTakeUsd),
                            emphasize: true
                        )
                    }
                    .padding(12)
                    .background(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(Color(.secondarySystemGroupedBackground))
                    )
                } else {
                    Text("Enter a valid amount to preview the pricing breakdown.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    @ViewBuilder
    private func countryFeeGroup<Content: View>(
        title: String,
        countries: [String],
        @ViewBuilder content: @escaping (String) -> Content
    ) -> some View {
        CollapsibleCountryFeeGroup(title: title, countries: countries, content: content)
    }

    @ViewBuilder
    private func feeSubsection(title: String, caption: String, @ViewBuilder fields: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                Text(caption)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            VStack(alignment: .leading, spacing: 12) {
                fields()
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Color(.tertiarySystemGroupedBackground))
            )
        }
    }

    @ViewBuilder
    private var actionsCard: some View {
        card(tint: .purple) {
            Text("Actions")
                .font(.title3.weight(.semibold))

            Button {
                Task { await viewModel.save() }
            } label: {
                if viewModel.isSaving {
                    ProgressView()
                        .tint(.white)
                        .frame(maxWidth: .infinity)
                } else {
                    Text("Save changes")
                        .font(.subheadline.weight(.bold))
                        .frame(maxWidth: .infinity)
                }
            }
            .buttonStyle(.borderedProminent)
            .tint(.purple)
            .disabled(!viewModel.canSave)

            Button("Restore last loaded") {
                viewModel.restoreLastLoaded()
            }
            .buttonStyle(.bordered)
            .disabled(!viewModel.hasUnsavedChanges || viewModel.isSaving || viewModel.isLoading)

            Button("Apply recommended defaults") {
                viewModel.applyDefaults()
            }
            .buttonStyle(.bordered)
            .disabled(viewModel.isSaving || viewModel.isLoading)

            if viewModel.hasMissingFields {
                Button {
                    Task { await viewModel.backfillMissingFields() }
                } label: {
                    Text("Backfill missing fee fields")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .disabled(!viewModel.canBackfillMissingFields)
            }

            Text("Saved values apply to new wallet, ticket, and payout activity—not retroactively to past ledger rows. Remittance corridor values are stored for launch tuning while live FX charging stays on the active transfer path.")
                .font(.caption2)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder
    private func numberField(_ title: String, text: Binding<String>, icon: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: icon)
                    .foregroundStyle(.secondary)
                Text(title)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
            }

            TextField(title, text: text)
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .background(Color(.tertiarySystemBackground))
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
    }

    @ViewBuilder
    private func compactMetricCard(
        title: String,
        value: String,
        subtitle: String,
        tint: Color
    ) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
            Text(value)
                .font(.title3.weight(.bold))
                .foregroundStyle(.primary)
            Text(subtitle)
                .font(.caption)
                .foregroundStyle(tint)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(tint.opacity(0.08))
        )
    }

    @ViewBuilder
    private func previewRow(label: String, value: String, emphasize: Bool = false) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(label)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
            Spacer(minLength: 8)
            Text(value)
                .font(emphasize ? .subheadline.weight(.bold) : .subheadline.weight(.semibold))
                .foregroundStyle(emphasize ? .primary : .secondary)
                .multilineTextAlignment(.trailing)
        }
    }

    private func combinedDefaultFeeLabel(baseText: String, topUpText: String) -> String {
        let base = Double(baseText.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0
        let topUp = Double(topUpText.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0
        return String(format: "%.2f", base + topUp)
    }

    private func swiftDefaultFeeSubtitle() -> String {
        let provider = Double(viewModel.remittanceDefaultSwiftProviderFeeUsd.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0
        let providerRate = Double(viewModel.remittanceSwiftProviderFeeRate.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0
        let fixedTopUp = Double(viewModel.remittanceDefaultSwiftTopUpUsd.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0
        let ownerRate = Double(viewModel.remittanceSwiftTopUpRate.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0
        return String(format: "Partner $%.2f + %.2f%% • You $%.2f + %.2f%%", provider, providerRate * 100, fixedTopUp, ownerRate * 100)
    }

    @ViewBuilder
    private func countryFeeField(
        _ country: String,
        text: Binding<String>,
        icon: String,
        placeholder: String = "0.00"
    ) -> some View {
        HStack(spacing: 12) {
            Label(country, systemImage: icon)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)

            Spacer(minLength: 8)

            TextField(placeholder, text: text)
                .multilineTextAlignment(.trailing)
                .keyboardType(.decimalPad)
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .frame(width: 110)
                .background(Color(.tertiarySystemBackground))
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
    }

    @ViewBuilder
    private func card<Content: View>(tint: Color, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            content()
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .fill(Color(.systemBackground))
                .shadow(color: .black.opacity(0.06), radius: 8, y: 3)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .stroke(tint.opacity(0.12), lineWidth: 1)
        )
    }
}

private struct CollapsibleCountryFeeGroup<Content: View>: View {
    let title: String
    let countries: [String]
    @ViewBuilder let content: (String) -> Content
    @State private var isExpanded = false

    var body: some View {
        DisclosureGroup(isExpanded: $isExpanded) {
            LazyVStack(spacing: 10) {
                ForEach(countries, id: \.self) { country in
                    content(country)
                }
            }
            .padding(.top, 8)
        } label: {
            HStack {
                Text(title)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer(minLength: 8)
                Text("\(countries.count) corridors")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color(.secondarySystemGroupedBackground))
        )
    }
}
