import Foundation
import SwiftUI
import Combine

private enum OrganizerWalletLedgerFilter: String, CaseIterable, Identifiable {
    case all = "All"
    case participants = "Settlements"
    case transfers = "Archived"

    var id: String { rawValue }
}

private enum OrganizerWalletLedgerKind {
    case participantIncome
    case ticketNetInGlobalWallet
    case participantRefund
    case fromGlobal
    case toGlobal

    var icon: String {
        switch self {
        case .participantIncome: return "person.2.fill"
        case .ticketNetInGlobalWallet: return "wallet.pass.fill"
        case .participantRefund: return "arrow.uturn.backward.circle.fill"
        case .fromGlobal: return "arrow.down.left.circle.fill"
        case .toGlobal: return "arrow.up.right.circle.fill"
        }
    }

    var tint: Color {
        switch self {
        case .participantIncome: return .green
        case .ticketNetInGlobalWallet: return .teal
        case .participantRefund: return .red
        case .fromGlobal: return .blue
        case .toGlobal: return .orange
        }
    }

    var isTransfer: Bool {
        switch self {
        case .fromGlobal, .toGlobal: return true
        case .participantIncome, .ticketNetInGlobalWallet, .participantRefund: return false
        }
    }
}

private struct OrganizerWalletLedgerItem: Identifiable {
    let id: String
    let kind: OrganizerWalletLedgerKind
    let title: String
    let subtitle: String
    let amount: Double
    let status: String
    let date: Date?
}

private struct OrganizerWalletSummaryState {
    var currency: String = "USD"
    var globalBalance: Double = 0
    var participantIncome: Double = 0
    var participantRefunds: Double = 0
    var transferIn: Double = 0
    var transferOut: Double = 0
    var availableBalance: Double = 0
}
@MainActor
private final class OrganizerWalletViewModel: ObservableObject {
    @Published private(set) var summary = OrganizerWalletSummaryState()
    @Published private(set) var ledger: [OrganizerWalletLedgerItem] = []
    @Published var selectedFilter: OrganizerWalletLedgerFilter = .all
    @Published var isLoading = false
    @Published var isSubmitting = false
    @Published var statusMessage: String?
    @Published var errorMessage: String?

    private let organizerRepository = OrganizerRepository()
    private let globalWalletRepository = GlobalWalletRepository()

    var visibleLedger: [OrganizerWalletLedgerItem] {
        switch selectedFilter {
        case .all:
            return ledger
        case .participants:
            return ledger.filter { !$0.kind.isTransfer }
        case .transfers:
            return ledger.filter { $0.kind.isTransfer }
        }
    }

    func refresh(uid: String) async {
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }

        do {
            async let appTask = organizerRepository.fetchManagedApplications(uid: uid)
            async let transferTask = organizerRepository.fetchOrganizerWalletTransfers(uid: uid, limit: 200)
            async let globalSummaryTask = globalWalletRepository.fetchSummary(uid: uid)

            let applications = try await appTask
            let transfers = try await transferTask
            let globalSummary = try await globalSummaryTask

            rebuildLedger(applications: applications, transfers: transfers, globalSummary: globalSummary)
            statusMessage = "Settlement mirror updated."
        } catch {
            errorMessage = AppErrorMapper.message(from: error)
        }
    }

    func submitTransfer(
        uid: String,
        type: OrganizerWalletTransferType,
        amount: Double,
        note: String
    ) async {
        let organizerTransfersEnabled = false
        guard organizerTransfersEnabled else {
            errorMessage = "Organizer wallet transfers are disabled while money movement migrates to licensed provider rails."
            return
        }

        guard amount > 0 else {
            errorMessage = "Enter a valid amount."
            return
        }
        if type == .toGlobal && amount > summary.availableBalance {
            errorMessage = "Insufficient organizer wallet balance."
            return
        }
        if type == .fromGlobal && amount > summary.globalBalance {
            errorMessage = "Insufficient global wallet balance for this deposit."
            return
        }

        isSubmitting = true
        errorMessage = nil
        defer { isSubmitting = false }

        do {
            _ = try await organizerRepository.createOrganizerWalletTransfer(
                uid: uid,
                type: type,
                amount: amount,
                note: note
            )
            statusMessage = type == .fromGlobal
                ? "Amount added to organizer wallet from global wallet."
                : "Amount moved from organizer wallet to global wallet."
            await refresh(uid: uid)
        } catch {
            errorMessage = AppErrorMapper.message(from: error)
        }
    }

    func amountLabel(_ amount: Double) -> String {
        Self.currencyFormatter.currencyCode = summary.currency
        return Self.currencyFormatter.string(from: NSNumber(value: amount)) ?? String(format: "$%.2f", amount)
    }

    func signedAmountLabel(_ amount: Double) -> String {
        let prefix = amount >= 0 ? "+" : "-"
        return "\(prefix)\(amountLabel(abs(amount)))"
    }

    private func rebuildLedger(
        applications: [OrganizerManagedApplicationItem],
        transfers: [OrganizerWalletTransferEntry],
        globalSummary: WalletSummary
    ) {
        var participantIncome = 0.0
        var participantRefunds = 0.0
        var transferIn = 0.0
        var transferOut = 0.0
        var combined: [OrganizerWalletLedgerItem] = []

        for item in applications {
            let fallbackAmount = item.ticketPrice ?? 0
            let settled = max(item.settledAmount ?? fallbackAmount, 0)
            guard settled > 0 else { continue }

            let volunteerName = item.volunteerName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ? "Participant"
                : item.volunteerName
            let eventTitle = item.eventTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ? "Event"
                : item.eventTitle

            if item.status.isApprovedLike {
                let isSettlementComplete = item.isTicketNetSettledIntoGlobalWallet
                if isSettlementComplete {
                    participantIncome += settled
                }
                combined.append(
                    OrganizerWalletLedgerItem(
                        id: isSettlementComplete ? "app-global-\(item.id)" : "app-income-\(item.id)",
                        kind: isSettlementComplete ? .ticketNetInGlobalWallet : .participantIncome,
                        title: isSettlementComplete ? "Provider settlement received" : "Provider payout pending",
                        subtitle: "\(eventTitle) · \(volunteerName)",
                        amount: settled,
                        status: isSettlementComplete ? "SETTLED" : (item.organizerPayoutStatus ?? "PAYOUT_PENDING"),
                        date: item.appliedAt
                    )
                )
            } else if (item.status.isRejectedLike || item.status == .withdrawn), item.hasConfirmedTicketRefund {
                participantRefunds += settled
                combined.append(
                    OrganizerWalletLedgerItem(
                        id: "app-refund-\(item.id)",
                        kind: .participantRefund,
                        title: "Refund to \(volunteerName)",
                        subtitle: eventTitle,
                        amount: -settled,
                        status: "REFUNDED",
                        date: item.appliedAt
                    )
                )
            }
        }

        for transfer in transfers {
            switch transfer.type {
            case .fromGlobal:
                transferIn += transfer.amount
                combined.append(
                    OrganizerWalletLedgerItem(
                        id: "transfer-\(transfer.id)",
                        kind: .fromGlobal,
                        title: "Archived add from main wallet",
                        subtitle: transfer.note ?? "Legacy internal transfer",
                        amount: transfer.amount,
                        status: transfer.status,
                        date: transfer.createdAt
                    )
                )
            case .toGlobal:
                transferOut += transfer.amount
                combined.append(
                    OrganizerWalletLedgerItem(
                        id: "transfer-\(transfer.id)",
                        kind: .toGlobal,
                        title: "Archived return to main wallet",
                        subtitle: transfer.note ?? "Legacy internal transfer",
                        amount: -transfer.amount,
                        status: transfer.status,
                        date: transfer.createdAt
                    )
                )
            }
        }

        summary = OrganizerWalletSummaryState(
            currency: globalSummary.currency,
            globalBalance: globalSummary.balance,
            participantIncome: participantIncome,
            participantRefunds: participantRefunds,
            transferIn: transferIn,
            transferOut: transferOut,
            availableBalance: max(0, participantIncome - participantRefunds)
        )

        ledger = combined.sorted { ($0.date ?? .distantPast) > ($1.date ?? .distantPast) }
    }

    private static let currencyFormatter: NumberFormatter = {
        let formatter = NumberFormatter()
        formatter.numberStyle = .currency
        formatter.maximumFractionDigits = 2
        return formatter
    }()
}

struct OrganizerWalletView: View {
    let user: AppSessionUser
    @StateObject private var viewModel = OrganizerWalletViewModel()

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                headerCard
                settlementFlowCard
                ledgerCard
            }
            .padding(.horizontal, 16)
            .padding(.top, 12)
            .padding(.bottom, 24)
        }
        .background(
            LinearGradient(
                colors: [
                    Color(.systemGroupedBackground),
                    Color(.secondarySystemGroupedBackground).opacity(0.45)
                ],
                startPoint: .top,
                endPoint: .bottom
            )
            .ignoresSafeArea()
        )
        .task { await viewModel.refresh(uid: user.uid) }
        .refreshable { await viewModel.refresh(uid: user.uid) }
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
    private var headerCard: some View {
        ZStack(alignment: .topTrailing) {
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [
                            Color(red: 0.09, green: 0.18, blue: 0.34),
                            Color(red: 0.11, green: 0.36, blue: 0.52),
                            Color(red: 0.10, green: 0.50, blue: 0.68)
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
                Text("Settlement Mirror")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.white.opacity(0.88))
                Text(viewModel.amountLabel(viewModel.summary.globalBalance))
                    .font(.system(size: 30, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
                Text("Shows the live wallet mirror plus event settlement activity. Paid events do not sit in an in-app organizer ledger.")
                    .font(.subheadline)
                    .foregroundStyle(.white.opacity(0.88))

                HStack(spacing: 8) {
                    walletPill(
                        title: "Event Settled",
                        value: viewModel.amountLabel(viewModel.summary.participantIncome),
                        icon: "person.2.fill"
                    )
                    walletPill(
                        title: "Net After Refunds",
                        value: viewModel.amountLabel(viewModel.summary.availableBalance),
                        icon: "arrow.left.arrow.right.circle.fill"
                    )
                }
            }
            .padding(18)

            if viewModel.isLoading {
                ProgressView()
                    .tint(.white)
                    .padding(14)
            }
        }
        .shadow(color: Color.black.opacity(0.12), radius: 14, x: 0, y: 8)
    }

    @ViewBuilder
    private var settlementFlowCard: some View {
        organizerCard {
            VStack(alignment: .leading, spacing: 12) {
                Text("Settlement Flow")
                    .font(.headline.weight(.semibold))
                Text("Ticket sales route through the best live collection lane for the organizer corridor, then settle to the saved provider destination or live wallet mirror. No customer funds are held in-app here.")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                HStack(spacing: 10) {
                    NavigationLink {
                        PaymentMethodsView(user: user)
                    } label: {
                        transferButton(
                            title: "Receive Route",
                            subtitle: "Bank, mobile money, or business payouts",
                            icon: "arrow.triangle.branch",
                            tint: .blue
                        )
                    }
                    .buttonStyle(.plain)

                    NavigationLink {
                        GlobalWalletHomeView(user: user)
                    } label: {
                        transferButton(
                            title: "Main Wallet",
                            subtitle: "Open the live wallet mirror",
                            icon: "wallet.pass.fill",
                            tint: .orange
                        )
                    }
                    .buttonStyle(.plain)
                }

                if viewModel.visibleLedger.contains(where: { $0.kind.isTransfer }) {
                    Label("Archived transfer rows are shown below for history only. New organizer money movement follows provider-backed settlement lanes.", systemImage: "clock.arrow.trianglehead.counterclockwise.rotate.90")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                if let status = viewModel.statusMessage, !status.isEmpty {
                    Text(status)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    @ViewBuilder
    private var ledgerCard: some View {
        organizerCard {
            VStack(alignment: .leading, spacing: 12) {
                Text("Settlement Activity")
                    .font(.headline.weight(.semibold))

                Picker("Ledger Filter", selection: $viewModel.selectedFilter) {
                    ForEach(OrganizerWalletLedgerFilter.allCases) { filter in
                        Text(filter.rawValue).tag(filter)
                    }
                }
                .pickerStyle(.segmented)

                OrganizerWalletMetricRow(
                    incomeLabel: viewModel.amountLabel(viewModel.summary.participantIncome),
                    refundLabel: viewModel.amountLabel(viewModel.summary.participantRefunds),
                    fromGlobalLabel: viewModel.amountLabel(viewModel.summary.transferIn),
                    toGlobalLabel: viewModel.amountLabel(viewModel.summary.transferOut)
                )

                if viewModel.visibleLedger.isEmpty {
                    Text("No settlement activity yet.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.vertical, 6)
                } else {
                    VStack(spacing: 10) {
                        ForEach(viewModel.visibleLedger) { item in
                            OrganizerWalletLedgerRow(
                                item: item,
                                amountLabel: viewModel.signedAmountLabel(item.amount)
                            )
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func walletPill(title: String, value: String, icon: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: icon)
                .font(.caption.weight(.semibold))
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.caption2)
                    .foregroundStyle(.white.opacity(0.86))
                Text(value)
                    .font(.caption.weight(.semibold))
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(.ultraThinMaterial, in: Capsule())
        .foregroundStyle(.white)
    }

    @ViewBuilder
    private func transferButton(title: String, subtitle: String, icon: String, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Image(systemName: icon)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(tint)
                .frame(width: 30, height: 30)
                .background(Circle().fill(tint.opacity(0.16)))
            Text(title)
                .font(.subheadline.weight(.semibold))
            Text(subtitle)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Color(.secondarySystemGroupedBackground))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(tint.opacity(0.20), lineWidth: 1)
        )
    }

    @ViewBuilder
    private func organizerCard<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        VStack { content() }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(14)
            .background(Color(.systemBackground))
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .stroke(Color.black.opacity(0.06), lineWidth: 1)
            )
            .shadow(color: Color.black.opacity(0.05), radius: 8, x: 0, y: 4)
    }
}

private struct OrganizerWalletMetricRow: View {
    let incomeLabel: String
    let refundLabel: String
    let fromGlobalLabel: String
    let toGlobalLabel: String

    var body: some View {
        let columns = [GridItem(.adaptive(minimum: 130), spacing: 8)]
        LazyVGrid(columns: columns, spacing: 8) {
            metricTile(title: "Settled", value: incomeLabel, tint: .green)
            metricTile(title: "Refunds", value: refundLabel, tint: .red)
            metricTile(title: "Archived In", value: fromGlobalLabel, tint: .blue)
            metricTile(title: "Archived Out", value: toGlobalLabel, tint: .orange)
        }
    }

    @ViewBuilder
    private func metricTile(title: String, value: String, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.primary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(tint.opacity(0.10))
        )
    }
}

private struct OrganizerWalletLedgerRow: View {
    let item: OrganizerWalletLedgerItem
    let amountLabel: String

    private static let dateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        return formatter
    }()

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: item.kind.icon)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(item.kind.tint)
                .frame(width: 34, height: 34)
                .background(Circle().fill(item.kind.tint.opacity(0.16)))

            VStack(alignment: .leading, spacing: 2) {
                Text(item.title)
                    .font(.subheadline.weight(.semibold))
                Text(item.subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text(item.date.map { Self.dateFormatter.string(from: $0) } ?? "Recently")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }

            Spacer(minLength: 8)

            VStack(alignment: .trailing, spacing: 4) {
                Text(amountLabel)
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(item.amount >= 0 ? Color.green : Color.red)
                Text(item.status.uppercased())
                    .font(.caption2.weight(.semibold))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(
                        Capsule()
                            .fill(item.kind.tint.opacity(0.12))
                    )
            }
        }
        .padding(10)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Color(.secondarySystemGroupedBackground))
        )
    }
}

private struct OrganizerWalletTransferSheet: View {
    let type: OrganizerWalletTransferType
    let currencyCode: String
    let availableBalance: Double
    let isSubmitting: Bool
    let onSubmit: (Double, String) -> Void
    let onCancel: () -> Void

    @State private var amountText = ""
    @State private var noteText = ""

    private var parsedAmount: Double {
        let cleaned = amountText
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: ",", with: "")
        return Double(cleaned) ?? 0
    }

    private var canSubmit: Bool {
        guard parsedAmount > 0 else { return false }
        if type == .toGlobal && parsedAmount > availableBalance {
            return false
        }
        return !isSubmitting
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Text(type == .fromGlobal ? "Legacy add from Global Wallet" : "Legacy return to Global Wallet")
                        .font(.headline)
                    Text("Amount")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    TextField("0.00", text: $amountText)
                        .keyboardType(.decimalPad)
                    TextField("Note (optional)", text: $noteText)
                }

                Section {
                    HStack {
                        Text("Organizer balance")
                        Spacer()
                        Text(currency(availableBalance))
                            .foregroundStyle(.secondary)
                    }
                    if type == .toGlobal && parsedAmount > availableBalance {
                        Text("Amount exceeds organizer wallet balance.")
                            .font(.caption)
                            .foregroundStyle(.red)
                    }
                }
            }
            .navigationTitle(type == .fromGlobal ? "Legacy Add" : "Legacy Return")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Cancel", action: onCancel)
                        .disabled(isSubmitting)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        onSubmit(parsedAmount, noteText)
                    } label: {
                        if isSubmitting {
                            ProgressView()
                        } else {
                            Text("Submit")
                        }
                    }
                    .disabled(!canSubmit)
                }
            }
        }
    }

    private func currency(_ amount: Double) -> String {
        Self.currencyFormatter.currencyCode = currencyCode
        return Self.currencyFormatter.string(from: NSNumber(value: amount)) ?? String(format: "$%.2f", amount)
    }

    private static let currencyFormatter: NumberFormatter = {
        let formatter = NumberFormatter()
        formatter.numberStyle = .currency
        formatter.maximumFractionDigits = 2
        return formatter
    }()
}

extension OrganizerWalletTransferType: Identifiable {
    var id: String { rawValue }
}
