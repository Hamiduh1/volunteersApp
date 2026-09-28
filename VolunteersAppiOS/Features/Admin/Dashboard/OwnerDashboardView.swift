import SwiftUI
import UIKit

struct OwnerDashboardView: View {
    private enum SectionAnchor {
        static let dashboard = "owner_dashboard_home"
        static let totals = "owner_totals"
        static let sources = "owner_sources"
        static let countries = "owner_countries"
        static let settlementReports = "owner_settlement_reports"
        static let window = "owner_window"
        static let transactions = "owner_transactions"
    }

    let user: AppSessionUser
    private let embedded: Bool
    @StateObject private var viewModel = OwnerDashboardViewModel()
    @State private var showCountryPicker = false
    @State private var showShareSheet = false
    @State private var shareItems: [Any] = []

    init(user: AppSessionUser, embedded: Bool = false) {
        self.user = user
        self.embedded = embedded
    }

    private var totalEarnings: Double {
        if viewModel.summary.totalCollected > 0 { return viewModel.summary.totalCollected }
        return [
            viewModel.summary.stripeForexEarnings,
            viewModel.summary.stripeTransactionOwnerFees,
            viewModel.summary.mobileMoneyHiddenFee,
            viewModel.summary.remittanceTopUpRevenue,
            viewModel.summary.walletExternalCurrencyChangeFee,
            viewModel.summary.blindDateFees,
            viewModel.summary.eventTicketOwnerFee,
            viewModel.summary.agentAuthorizationFees,
            viewModel.summary.agentCashoutOwnerShare,
            viewModel.summary.marketplacePlatinumFee,
            viewModel.summary.garageSaleFee,
            viewModel.summary.otherIncome
        ].reduce(0, +)
    }

    private var isOwner: Bool {
        user.role == .owner
    }

    var body: some View {
        Group {
            if embedded {
                dashboardContent
            } else {
                NavigationStack {
                    dashboardContent
                }
            }
        }
    }

    @ViewBuilder
    private var dashboardContent: some View {
        ScrollView {
            VStack(spacing: 14) {
                dashboardHomeCard
                    .id(SectionAnchor.dashboard)

                if let status = viewModel.statusMessage, !status.isEmpty {
                    Text(status)
                        .font(.subheadline)
                        .foregroundStyle(.green)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }

                AdminRoleResponsibilitiesCard(
                    screenKey: AdminRoleResponsibilitiesScreenKey.OWNER_DASHBOARD,
                    fallbackGuide: AdminRoleResponsibilitiesGuide(
                        roleTitle: "Platform Owner / Admin",
                        mission: "Keep operations safe, compliant, and financially accurate.",
                        responsibilities: [
                            "Monitor revenue totals, source mix, and country trends each day.",
                            "Approve sensitive reversals and investigate anomalies quickly.",
                            "Manage admin and associate access with least-privilege controls.",
                            "Review fee and configuration changes before they reach production."
                        ],
                        escalationRule: "Escalate fraud, legal disputes, or payout incidents immediately."
                    )
                )

                AdminRevenueSummaryCard(
                    eyebrow: "Revenue Reporting",
                    totalText: currency(totalEarnings),
                    settlementLine: "Provider-held settlement only. No in-app balance.",
                    windowLine: "\(viewModel.activeWindow.label) net revenue: \(currency(viewModel.filteredNetRevenue))"
                )
                .id(SectionAnchor.totals)

                AdminSectionCard(
                    title: "Afriex Provider Settlement Mirror",
                    subtitle: "Payout float reported by Afriex. It is held by the provider, not by SoftSolutions, and is not an end-customer wallet.",
                    icon: "building.columns.circle.fill",
                    accent: .green
                ) {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("This is a read-only provider mirror for payout reconciliation. It is not platform revenue, a customer balance, or a cash-out balance inside the app. Refresh it after payout activity to pull the provider's latest record.")
                            .font(.caption)
                            .foregroundStyle(.secondary)

                        if let mirror = viewModel.afriexBusinessWalletMirror {
                            HStack(spacing: 8) {
                                operationPill(
                                    title: "Mode",
                                    value: mirror.liveMode.replacingOccurrences(of: "_", with: " ").capitalized,
                                    tint: .green
                                )
                                operationPill(
                                    title: "Corridor",
                                    value: "\(mirror.inScopeCountryCode) / \(mirror.inScopeCurrency)",
                                    tint: .blue
                                )
                                operationPill(
                                    title: mirror.isSandbox ? "Sandbox" : "Production",
                                    value: mirror.lastSyncStatus.capitalized,
                                    tint: mirror.lastSyncStatus == "ok" ? .mint : .orange
                                )
                            }

                            if mirror.balances.isEmpty {
                                Text("No provider-held payout amounts reported yet. Refresh to pull Afriex's latest settlement record.")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            } else {
                                VStack(spacing: 8) {
                                    ForEach(mirror.balances) { balance in
                                        sourceMetricRow(
                                            "Provider-held \(balance.currency)",
                                            balance.amount ?? 0,
                                            tint: .green
                                        )
                                    }
                                }
                            }

                            if let message = mirror.lastSyncMessage, !message.isEmpty {
                                Text(message)
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }

                            Text("Last sync: \(dateText(mirror.lastSyncedAt))")
                                .font(.caption2)
                                .foregroundStyle(.secondary)

                            if let topUpAt = mirror.lastTopUpAt, let topUpAmount = mirror.lastTopUpAmount {
                                Text("Last provider sandbox top-up: \(currency(topUpAmount, code: mirror.lastTopUpCurrency ?? "USD")) on \(dateText(topUpAt))")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                        } else {
                            AdminEmptyState(
                                icon: "arrow.triangle.2.circlepath",
                                title: "Mirror not initialized",
                                message: "Refresh once to pull the Afriex provider settlement record into Firestore."
                            )
                        }

                        Button {
                            Task { await viewModel.syncAfriexBusinessWalletMirror() }
                        } label: {
                            HStack {
                                if viewModel.isSyncingAfriexMirror {
                                    ProgressView()
                                } else {
                                    Image(systemName: "arrow.clockwise.circle.fill")
                                    Text("Refresh Afriex Mirror")
                                }
                                Spacer()
                            }
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(.green)
                        .disabled(viewModel.isSyncingAfriexMirror)

                        if viewModel.afriexBusinessWalletMirror?.isSandbox == true {
                            VStack(alignment: .leading, spacing: 8) {
                                Text("Provider sandbox top-up (SET-10)")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.secondary)
                                Text("Credits the provider's sandbox payout account for testing only. It never creates an app or customer balance.")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)

                                HStack(spacing: 10) {
                                    TextField("Amount", text: $viewModel.afriexTopUpAmountText)
                                        .keyboardType(.decimalPad)
                                        .padding(.horizontal, 12)
                                        .padding(.vertical, 10)
                                        .background(Color(.secondarySystemGroupedBackground))
                                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))

                                    TextField("Currency", text: $viewModel.afriexTopUpCurrency)
                                        .textInputAutocapitalization(.characters)
                                        .autocorrectionDisabled()
                                        .frame(width: 88)
                                        .padding(.horizontal, 12)
                                        .padding(.vertical, 10)
                                        .background(Color(.secondarySystemGroupedBackground))
                                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                                }

                                Button {
                                    Task { await viewModel.topupAfriexSandboxBusinessWallet() }
                                } label: {
                                    HStack {
                                        if viewModel.isToppingUpAfriexMirror {
                                            ProgressView()
                                        } else {
                                            Image(systemName: "plus.circle.fill")
                                            Text("Top Up Provider Sandbox")
                                        }
                                        Spacer()
                                    }
                                }
                                .buttonStyle(.bordered)
                                .disabled(viewModel.isToppingUpAfriexMirror)
                            }
                        }
                    }
                }

                AdminSectionCard(
                    title: "Stripe Provider Settlement Mirror",
                    subtitle: "Available and pending amounts reported by Stripe. These are provider-held settlement records, not a SoftSolutions wallet.",
                    icon: "creditcard.circle.fill",
                    accent: .indigo
                ) {
                    VStack(alignment: .leading, spacing: 12) {
                        if let mirror = viewModel.stripePlatformSettlementMirror {
                            HStack(spacing: 8) {
                                operationPill(
                                    title: "Environment",
                                    value: mirror.livemode ? "Production" : "Sandbox",
                                    tint: .indigo
                                )
                                operationPill(
                                    title: "Status",
                                    value: mirror.lastSyncStatus.capitalized,
                                    tint: mirror.lastSyncStatus == "ok" ? .mint : .orange
                                )
                            }

                            Text("Available at Stripe")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)
                            if mirror.available.isEmpty {
                                Text("No available provider settlement amounts reported.")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            } else {
                                VStack(spacing: 8) {
                                    ForEach(mirror.available) { balance in
                                        sourceMetricRow(
                                            "Stripe \(balance.currency)",
                                            balance.amount,
                                            tint: .indigo
                                        )
                                    }
                                }
                            }

                            Text("Pending at Stripe")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)
                            if mirror.pending.isEmpty {
                                Text("No pending provider settlement amounts reported.")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            } else {
                                VStack(spacing: 8) {
                                    ForEach(mirror.pending) { balance in
                                        sourceMetricRow(
                                            "Stripe \(balance.currency)",
                                            balance.amount,
                                            tint: .orange
                                        )
                                    }
                                }
                            }

                            if let message = mirror.lastSyncMessage, !message.isEmpty {
                                Text(message)
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }

                            Text("Last sync: \(dateText(mirror.lastSyncedAt))")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        } else {
                            AdminEmptyState(
                                icon: "arrow.triangle.2.circlepath",
                                title: "Mirror not initialized",
                                message: "Refresh once to pull Stripe's settlement record into Firestore."
                            )
                        }

                        Button {
                            Task { await viewModel.syncStripePlatformSettlementMirror() }
                        } label: {
                            HStack {
                                if viewModel.isSyncingStripeMirror {
                                    ProgressView()
                                } else {
                                    Image(systemName: "arrow.clockwise.circle.fill")
                                    Text("Refresh Stripe Mirror")
                                }
                                Spacer()
                            }
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(.indigo)
                        .disabled(viewModel.isSyncingStripeMirror)
                    }
                }

                AdminSectionCard(
                    title: "Revenue Sources",
                    subtitle: "Live breakdown of platform earnings",
                    icon: "chart.pie.fill",
                    accent: .orange
                ) {
                    VStack(spacing: 8) {
                        sourceMetricRow("Stripe FX", viewModel.summary.stripeForexEarnings, tint: .orange)
                        sourceMetricRow("Stripe Card Transaction Fee", viewModel.summary.stripeTransactionOwnerFees, tint: .blue)
                        sourceMetricRow("Mobile Hidden Fee", viewModel.summary.mobileMoneyHiddenFee, tint: .mint)
                        sourceMetricRow("Remittance Top-Up", viewModel.summary.remittanceTopUpRevenue, tint: .green)
                        sourceMetricRow("External Payout FX Fee", viewModel.summary.walletExternalCurrencyChangeFee, tint: .cyan)
                        sourceMetricRow("Blind Date Fees", viewModel.summary.blindDateFees, tint: .pink)
                        sourceMetricRow("Event Ticket Owner Fee", viewModel.summary.eventTicketOwnerFee, tint: .purple)
                        sourceMetricRow("Agent Authorization (Historical)", viewModel.summary.agentAuthorizationFees, tint: .indigo)
                        sourceMetricRow("Agent Cash-Out Share (Historical)", viewModel.summary.agentCashoutOwnerShare, tint: .teal)
                        sourceMetricRow("Marketplace Commission", viewModel.summary.marketplacePlatinumFee, tint: .yellow)
                        sourceMetricRow("Garage Sale Fee", viewModel.summary.garageSaleFee, tint: .brown)
                        sourceMetricRow("Other Income", viewModel.summary.otherIncome, tint: .blue)
                    }
                }
                .id(SectionAnchor.sources)

                AdminSectionCard(
                    title: "Agent Services",
                    subtitle: "Cash pickup, agent deposits, commissions, and cash-out remain disabled until a future provider-approved release.",
                    icon: "person.2.crop.square.stack.fill",
                    accent: .teal
                ) {
                    Label("Coming soon. Existing historical agent revenue entries remain in the audit ledger, but no new agent flow can start.", systemImage: "clock.badge.exclamationmark.fill")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                AdminSectionCard(
                    title: "Partner Network Mix",
                    subtitle: "Which partner rails are generating platform income",
                    icon: "arrow.left.arrow.right.circle.fill",
                    accent: .green
                ) {
                    VStack(spacing: 8) {
                        sourceMetricRow("Stripe", viewModel.displayedStripeRevenue, tint: .blue)
                        sourceMetricRow("Afriex", viewModel.displayedAfriexRevenue, tint: .green)
                        sourceMetricRow("Dahabshiil", viewModel.displayedDahabshiilRevenue, tint: .teal)
                        sourceMetricRow("Other", viewModel.displayedOtherRevenue, tint: .gray)
                    }
                }

                AdminSectionCard(
                    title: "Country Revenue Explorer",
                    subtitle: "Browse any country. Revenue totals come from transactions linked to users in that country.",
                    icon: "globe.americas.fill",
                    accent: .cyan
                ) {
                    VStack(alignment: .leading, spacing: 10) {
                        if viewModel.isCountryAnalyticsLoading {
                            HStack(spacing: 8) {
                                ProgressView()
                                    .controlSize(.small)
                                Text("Refreshing country analytics...")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }

                        VStack(alignment: .leading, spacing: 6) {
                            Text("Country")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)

                            Button {
                                showCountryPicker = true
                            } label: {
                                HStack {
                                    Label(
                                        viewModel.selectedCountry.isEmpty ? "Select a country" : viewModel.selectedCountry,
                                        systemImage: "globe.americas.fill"
                                    )
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(.primary)
                                    Spacer()
                                    Image(systemName: "chevron.down")
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(.secondary)
                                }
                                .padding(.horizontal, 12)
                                .padding(.vertical, 10)
                                .background(Color(.secondarySystemGroupedBackground))
                                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                            }
                            .buttonStyle(.plain)

                            Text("\(viewModel.countriesWithRevenueCount) with revenue • \(viewModel.availableCountries.count) available")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }

                        if !viewModel.selectedCountry.isEmpty {
                            VStack(alignment: .leading, spacing: 10) {
                                Text("\(viewModel.selectedCountry) total")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.secondary)
                                Text(currency(viewModel.selectedCountryTotal))
                                    .font(.title3.weight(.bold))

                                if viewModel.selectedCountrySourceBreakdown.isEmpty {
                                    Text("No revenue recorded for this country yet.")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                } else {
                                    ForEach(viewModel.selectedCountrySourceBreakdown, id: \.source) { item in
                                        sourceMetricRow(
                                            countryRevenueSourceLabel(item.source),
                                            item.amount,
                                            tint: countryRevenueSourceTint(item.source)
                                        )
                                    }
                                }
                            }
                        }

                        if !viewModel.topCountries.isEmpty {
                            Divider()
                                .padding(.vertical, 2)

                            VStack(alignment: .leading, spacing: 8) {
                                Text("Top Countries")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.secondary)

                                ForEach(Array(viewModel.topCountries.enumerated()), id: \.element.id) { index, row in
                                    Button {
                                        viewModel.selectCountry(row.country)
                                    } label: {
                                        HStack {
                                            Text("\(index + 1). \(row.country)")
                                                .font(.subheadline)
                                                .foregroundStyle(.primary)
                                            Spacer()
                                            Text(currency(row.total))
                                                .font(.subheadline.weight(.semibold))
                                                .foregroundStyle(.primary)
                                            if row.country == viewModel.selectedCountry {
                                                Image(systemName: "checkmark.circle.fill")
                                                    .font(.caption)
                                                    .foregroundStyle(.cyan)
                                            }
                                        }
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 8)
                                        .background(
                                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                                .fill(row.country == viewModel.selectedCountry
                                                    ? Color.cyan.opacity(0.12)
                                                    : Color(.secondarySystemGroupedBackground))
                                        )
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                    }
                }
                .id(SectionAnchor.countries)
                .sheet(isPresented: $showCountryPicker) {
                    OwnerCountryRevenuePickerSheet(
                        countries: viewModel.availableCountries,
                        selectedCountry: viewModel.selectedCountry,
                        countryHasRevenue: viewModel.countryHasRevenue(_:),
                        onSelect: { country in
                            viewModel.selectCountry(country)
                            showCountryPicker = false
                        }
                    )
                }

                AdminSectionCard(
                    title: "Settlement Reports",
                    subtitle: "Reconcile revenue and provider activity without moving funds through an owner wallet.",
                    icon: "doc.text.image.fill",
                    accent: .green
                ) {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(spacing: 8) {
                            operationPill(
                                title: "Window",
                                value: viewModel.activeWindow.label,
                                tint: .blue
                            )
                            operationPill(
                                title: "Revenue rows",
                                value: "\(viewModel.filteredTransactions.count)",
                                tint: .green
                            )
                            operationPill(
                                title: "Float rows",
                                value: "\(viewModel.partnerFloatRowsCount)",
                                tint: .teal
                            )
                        }

                        Text(viewModel.settlementReportSummary)
                            .font(.caption)
                            .foregroundStyle(.secondary)

                        Text(viewModel.settlementExportLine)
                            .font(.caption2)
                            .foregroundStyle(.secondary)

                        Text("Last update: \(dateText(viewModel.summary.lastUpdate))")
                            .font(.caption)
                            .foregroundStyle(.secondary)

                        HStack(spacing: 10) {
                            Button {
                                shareItems = [viewModel.settlementSummaryShareText()]
                                showShareSheet = true
                            } label: {
                                HStack {
                                    Image(systemName: "square.and.arrow.up.fill")
                                    Text("Share Summary")
                                    Spacer()
                                }
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(.green)

                            Button {
                                guard let exportURL = viewModel.settlementExportFileURL() else { return }
                                shareItems = [exportURL]
                                showShareSheet = true
                            } label: {
                                HStack {
                                    Image(systemName: "tablecells.badge.ellipsis")
                                    Text("Export CSV")
                                    Spacer()
                                }
                            }
                            .buttonStyle(.bordered)
                        }

                        Text("Owner cash-out into the app wallet stays disabled. Stripe and provider business settlements should land in your external business bank account, while this dashboard remains an accounting mirror.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .id(SectionAnchor.settlementReports)

                AdminSectionCard(
                    title: "Task Links",
                    subtitle: "Moderation and compliance workflows",
                    icon: "square.grid.2x2.fill",
                    accent: .blue
                ) {
                    VStack(spacing: 2) {
                        AdminRouteRow(
                            title: "Payout Queue",
                            subtitle: "Review commerce payout settlement requests",
                            icon: "tray.full.fill",
                            accent: AdminDesign.operationsAccent
                        ) {
                            AdminPayoutQueueView(user: user)
                        }

                        AdminRouteRow(
                            title: "Archived Deposit Queue",
                            subtitle: "Review historical top-up cleanup items",
                            icon: "tray.and.arrow.down.fill",
                            accent: AdminDesign.operationsAccent
                        ) {
                            AdminDepositQueueView(user: user)
                        }

                        AdminRouteRow(
                            title: "Associates",
                            subtitle: "Search users and support operations",
                            icon: "person.2.badge.gearshape",
                            accent: AdminDesign.operationsAccent
                        ) {
                            SupportConsoleView(user: user, embedded: true)
                        }

                        AdminRouteRow(
                            title: "Disputes",
                            subtitle: "Review escalations and user complaint cases",
                            icon: "exclamationmark.bubble.fill",
                            accent: AdminDesign.operationsAccent
                        ) {
                            OwnerUserReportsView(mode: .disputes)
                        }

                        AdminRouteRow(
                            title: "User Reports",
                            subtitle: "Review submitted abuse and moderation reports",
                            icon: "doc.text.magnifyingglass",
                            accent: AdminDesign.operationsAccent
                        ) {
                            OwnerUserReportsView(mode: .reports)
                        }

                        AdminRouteRow(
                            title: "KYC",
                            subtitle: "Inspect verification and profile status",
                            icon: "person.text.rectangle.fill",
                            accent: AdminDesign.operationsAccent
                        ) {
                            OwnerKYCReviewView()
                        }

                        AdminRouteRow(
                            title: "Fee Settings",
                            subtitle: "Adjust revenue and fee configuration",
                            icon: "slider.horizontal.3",
                            accent: AdminDesign.configAccent
                        ) {
                            OwnerFeeSettingsView()
                        }

                        AdminRouteRow(
                            title: "System Config",
                            subtitle: "Toggle global operational controls",
                            icon: "server.rack",
                            accent: AdminDesign.configAccent
                        ) {
                            OwnerSystemConfigView()
                        }
                    }
                }

                if isOwner {
                    AdminSectionCard(
                        title: "Access Management",
                        subtitle: "Grant admin dashboard access by email",
                        icon: "person.badge.key.fill",
                        accent: AdminDesign.configAccent
                    ) {
                        Text("Grant admin by email")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        TextField("user@example.com", text: $viewModel.adminGrantEmail)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .keyboardType(.emailAddress)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 10)
                            .background(Color(.tertiarySystemBackground))
                            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        Button {
                            Task { await viewModel.grantAdminAccess(ownerId: user.uid) }
                        } label: {
                            if viewModel.isGrantingAdmin {
                                ProgressView()
                                    .frame(maxWidth: .infinity)
                            } else {
                                Text("Grant Admin Access")
                                    .font(.subheadline.weight(.bold))
                                    .frame(maxWidth: .infinity)
                            }
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(AdminDesign.configAccent)
                        .disabled(viewModel.adminGrantEmail.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || viewModel.isGrantingAdmin)
                    }
                }

                AdminSectionCard(
                    title: "Transaction Window",
                    subtitle: "Filter recent revenue activity by time range",
                    icon: "calendar.badge.clock",
                    accent: .blue
                ) {
                    Picker("Range", selection: $viewModel.activeWindow) {
                        ForEach(OwnerRevenueWindow.allCases) { window in
                            Text(window.label).tag(window)
                        }
                    }
                    .pickerStyle(.segmented)
                    Text("Showing \(viewModel.filteredTransactions.count) transaction(s)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .id(SectionAnchor.window)

                AdminSectionCard(
                    title: "Recent Revenue Transactions",
                    subtitle: "Latest platform earnings in the selected window",
                    icon: "list.bullet.rectangle.fill",
                    accent: .green
                ) {
                    if viewModel.isLoading && viewModel.filteredTransactions.isEmpty {
                        HStack(spacing: 10) {
                            ProgressView()
                            Text("Loading revenue transactions...")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 8)
                    } else if viewModel.filteredTransactions.isEmpty {
                        AdminEmptyState(
                            icon: "chart.line.uptrend.xyaxis",
                            title: "No revenue transactions",
                            message: "No revenue transactions yet for this window."
                        )
                    } else {
                        VStack(spacing: 8) {
                            ForEach(viewModel.filteredTransactions.prefix(12)) { tx in
                                AdminQueueItemCard(accent: .green) {
                                    HStack {
                                        VStack(alignment: .leading, spacing: 4) {
                                            HStack(spacing: 8) {
                                                Text(countryRevenueSourceLabel(tx.source))
                                                    .font(.headline)
                                                if let network = viewModel.revenueNetworkLabel(for: tx) {
                                                    revenueProcessorBadge(network)
                                                }
                                            }
                                            if let note = tx.note, !note.isEmpty {
                                                Text(note)
                                                    .font(.caption)
                                                    .foregroundStyle(.secondary)
                                            }
                                            Text(dateText(tx.createdAt))
                                                .font(.caption2)
                                                .foregroundStyle(.secondary)
                                        }
                                        Spacer()
                                        Text(currency(tx.amount))
                                            .fontWeight(.semibold)
                                            .foregroundStyle(tx.amount >= 0 ? .green : .red)
                                    }
                                }
                            }
                        }
                    }
                }
                .id(SectionAnchor.transactions)
            }
            .padding()
        }
        .background(Color(.systemGroupedBackground))
        .navigationTitle("Owner Dashboard")
        .task { await viewModel.refresh() }
        .refreshable { await viewModel.refresh() }
        .sheet(isPresented: $showShareSheet, onDismiss: {
            shareItems = []
        }) {
            OwnerDashboardShareSheet(activityItems: shareItems)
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
    private var dashboardHomeCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Owner Command Center")
                        .font(.headline.weight(.bold))
                        .foregroundStyle(.white)
                    Text("Monitor provider-backed revenue and run operational actions quickly.")
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.84))
                }
                Spacer()
                Image(systemName: "chart.line.uptrend.xyaxis.circle.fill")
                    .font(.title2)
                    .foregroundStyle(.white.opacity(0.9))
            }

            HStack(spacing: 8) {
                dashboardMetric(value: currency(totalEarnings), label: "Total")
                dashboardMetric(value: "Provider-held", label: "Settlement")
                dashboardMetric(value: "\(viewModel.summary.transactionCount)", label: "Txns")
            }

            HStack(spacing: 10) {
                dashboardTile(
                    title: "Refresh",
                    subtitle: "Sync latest revenue",
                    icon: "arrow.clockwise.circle.fill",
                    tint: .blue
                ) {
                    Task { await viewModel.refresh() }
                }

                dashboardTile(
                    title: "Settlement Report",
                    subtitle: "Share owner revenue summary",
                    icon: "square.and.arrow.up.fill",
                    tint: .green
                ) {
                    shareItems = [viewModel.settlementSummaryShareText()]
                    showShareSheet = true
                }
            }

            VStack(alignment: .leading, spacing: 8) {
                Text("Quick Links")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.white.opacity(0.82))

                HStack(spacing: 8) {
                    NavigationLink {
                        AdminControlsHubView(user: user, embedded: true)
                    } label: {
                        dashboardShortcutLabel(title: "Admin Controls", icon: "switch.2")
                    }
                    .buttonStyle(.plain)

                    NavigationLink {
                        SupportConsoleView(user: user, embedded: true)
                    } label: {
                        dashboardShortcutLabel(title: "Support", icon: "person.2.badge.gearshape")
                    }
                    .buttonStyle(.plain)

                    NavigationLink {
                        GlobalWalletHomeView(user: user)
                    } label: {
                        dashboardShortcutLabel(title: "Wallet", icon: "wallet.pass.fill")
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(16)
        .background(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [
                            Color(red: 0.06, green: 0.15, blue: 0.24),
                            Color(red: 0.10, green: 0.29, blue: 0.40)
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
        )
        .overlay(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .stroke(Color.white.opacity(0.18), lineWidth: 1)
        )
    }

    @ViewBuilder
    private func dashboardMetric(value: String, label: String) -> some View {
        VStack(spacing: 2) {
            Text(value)
                .font(.caption.weight(.bold))
                .foregroundStyle(.white)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Text(label)
                .font(.caption2)
                .foregroundStyle(.white.opacity(0.78))
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 10)
                .fill(Color.white.opacity(0.14))
        )
    }

    @ViewBuilder
    private func dashboardTile(
        title: String,
        subtitle: String,
        icon: String,
        tint: Color,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: icon)
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(tint)
                    .frame(width: 28, height: 28)
                    .background(
                        Circle()
                            .fill(tint.opacity(0.18))
                    )

                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    Text(subtitle)
                        .font(.caption2)
                        .foregroundStyle(.white.opacity(0.75))
                        .lineLimit(1)
                }

                Spacer()

                Image(systemName: "chevron.right")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(.white.opacity(0.7))
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 11)
            .background(
                RoundedRectangle(cornerRadius: 10)
                    .fill(Color.white.opacity(0.12))
            )
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private func dashboardShortcutLabel(title: String, icon: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: icon)
                .font(.caption.weight(.bold))
            Text(title)
                .font(.caption.weight(.semibold))
                .lineLimit(1)
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity)
        .background(
            RoundedRectangle(cornerRadius: 10)
                .fill(Color.white.opacity(0.12))
        )
    }

    @ViewBuilder
    private func sourceMetricRow(_ label: String, _ value: Double, tint: Color) -> some View {
        HStack {
            HStack(spacing: 8) {
                Circle()
                    .fill(tint.opacity(0.8))
                    .frame(width: 8, height: 8)
                Text(label)
                    .font(.subheadline)
            }
            Spacer()
            Text(currency(value))
                .fontWeight(.semibold)
                .foregroundStyle(.primary)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 9)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color(.secondarySystemGroupedBackground))
        )
    }

    @ViewBuilder
    private func operationPill(title: String, value: String, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.caption2)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.primary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(tint.opacity(0.12))
        )
    }

    private func currency(_ value: Double) -> String {
        currency(value, code: "USD")
    }

    private func currency(_ value: Double, code: String) -> String {
        let f = NumberFormatter()
        f.numberStyle = .currency
        f.currencyCode = code
        return f.string(from: NSNumber(value: value)) ?? "\(code) \(value)"
    }

    private func percent(_ value: Double) -> String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .percent
        formatter.minimumFractionDigits = 0
        formatter.maximumFractionDigits = 1
        return formatter.string(from: NSNumber(value: value)) ?? "\(value * 100)%"
    }

    private func dateText(_ date: Date?) -> String {
        guard let date else { return "--" }
        return date.formatted(date: .abbreviated, time: .shortened)
    }

    private func countryRevenueSourceLabel(_ source: String) -> String {
        switch source {
        case "stripeForexEarnings":
            return "Stripe FX 0.5%"
        case "stripeTransactionOwnerFees":
            return "Stripe Card Transaction Fee"
        case "mobileMoneyHiddenFee":
            return "Hidden Mobile Money Fee"
        case "remittanceTopUpRevenue":
            return "Remittance Top-Up"
        case "walletExternalCurrencyChangeFee":
            return "External Payout FX Fee"
        case "blindDateFees":
            return "Blind Date Fees"
        case "agentAuthorizationFees":
            return "Agent Authorization"
        case "agentCashoutOwnerShare":
            return "Agent Cashout Owner Share"
        case "eventTicketOwnerFee":
            return "Event Ticket Owner Fee"
        case "advertisementFees", "adPostFee":
            return "Sponsored Ad Fee"
        case "marketplacePlatinumFee":
            return "Marketplace Platinum Fee"
        case "garageSaleFee":
            return "Garage Sale Fee"
        case "otherIncome":
            return "Other Income"
        default:
            return source.replacingOccurrences(of: "_", with: " ").capitalized
        }
    }

    private func countryRevenueSourceTint(_ source: String) -> Color {
        switch source {
        case "stripeForexEarnings":
            return .orange
        case "stripeTransactionOwnerFees":
            return .blue
        case "mobileMoneyHiddenFee":
            return .mint
        case "remittanceTopUpRevenue":
            return .green
        case "walletExternalCurrencyChangeFee":
            return .cyan
        case "blindDateFees":
            return .pink
        case "eventTicketOwnerFee":
            return .purple
        case "agentAuthorizationFees":
            return .indigo
        case "agentCashoutOwnerShare":
            return .teal
        case "marketplacePlatinumFee":
            return .yellow
        case "garageSaleFee":
            return .brown
        default:
            return .blue
        }
    }

    private func revenueProcessorBadge(_ processor: String) -> some View {
        let normalized = processor.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        let label: String
        let tint: Color
        switch normalized {
        case "STRIPE":
            label = "Stripe"
            tint = .blue
        case "AFRIEX":
            label = "Afriex"
            tint = .green
        case "DAHABSHIIL", "DAHABSHIIL_CONNECT":
            label = "Dahabshiil"
            tint = .teal
        default:
            label = processor
            tint = .gray
        }

        return Text(label)
            .font(.caption2.weight(.bold))
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(
                Capsule()
                    .fill(tint.opacity(0.14))
            )
            .foregroundStyle(tint)
    }
}

private struct OwnerDashboardShareSheet: UIViewControllerRepresentable {
    let activityItems: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: activityItems, applicationActivities: nil)
    }

    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {
        // The sheet is recreated whenever the dashboard prepares a new summary or CSV export.
    }
}

private struct OwnerCountryRevenuePickerSheet: View {
    let countries: [String]
    let selectedCountry: String
    let countryHasRevenue: (String) -> Bool
    let onSelect: (String) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var query = ""

    private var filteredCountries: [String] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return countries }
        return countries.filter { $0.localizedCaseInsensitiveContains(trimmed) }
    }

    var body: some View {
        NavigationStack {
            List {
                if filteredCountries.isEmpty {
                    Text("No country matches that search.")
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(filteredCountries, id: \.self) { country in
                        Button {
                            onSelect(country)
                        } label: {
                            HStack {
                                Text(country)
                                    .foregroundStyle(.primary)
                                Spacer()
                                if countryHasRevenue(country) {
                                    Text("Has revenue")
                                        .font(.caption2.weight(.semibold))
                                        .foregroundStyle(.green)
                                }
                                if country == selectedCountry {
                                    Image(systemName: "checkmark")
                                        .foregroundStyle(.cyan)
                                }
                            }
                        }
                    }
                }
            }
            .navigationTitle("Select Country")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $query, prompt: "Search countries")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
    }
}
