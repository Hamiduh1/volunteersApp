import SwiftUI

struct WalletTransactionHistoryView: View {
    private enum SectionAnchor {
        static let dashboard = "history_dashboard"
        static let filters = "history_filters"
        static let receipts = "history_receipts"
    }

    let user: AppSessionUser
    let initialFilter: WalletTransactionFilter
    @StateObject private var viewModel = WalletTransactionHistoryViewModel()
    @State private var didApplyInitialFilter = false
    @State private var selectedDetailTransaction: WalletTransactionRecord?

    init(user: AppSessionUser, initialFilter: WalletTransactionFilter = .all) {
        self.user = user
        self.initialFilter = initialFilter
    }

    var body: some View {
        ScrollViewReader { proxy in
            List {
                Section {
                    dashboardHomeCard(proxy: proxy)
                        .id(SectionAnchor.dashboard)
                }

                if WalletProductReleasePolicy.isTransactionOnlyRelease {
                    Section {
                        Text("Direct transfer activity is live. This app does not hold a wallet balance—history here is for Send Money collections and payouts.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                }

                if let status = viewModel.statusMessage, !status.isEmpty {
                    Section {
                        Text(status)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                }

                Section {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(displayedFilters) { option in
                                filterButton(filterTitle(option), filter: option)
                            }
                        }
                    }
                    .scrollClipDisabled()
                    .id(SectionAnchor.filters)
                }

                Section("Receipts & Activity") {
                    if viewModel.isLoading && viewModel.filteredItems.isEmpty {
                        ProgressView("Loading transactions...")
                    } else if viewModel.filteredItems.isEmpty {
                        Text(emptyStateMessage)
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(viewModel.filteredItems) { tx in
                            Button {
                                selectedDetailTransaction = tx
                            } label: {
                                VStack(alignment: .leading, spacing: 8) {
                                    HStack(alignment: .top, spacing: 10) {
                                        CountryFlagBadge(country: tx.recipientCountry, size: 42)
                                        VStack(alignment: .leading, spacing: 4) {
                                            Text(tx.title)
                                                .font(.headline)
                                            if let name = tx.recipientName?.trimmingCharacters(in: .whitespacesAndNewlines),
                                               !name.isEmpty {
                                                Text(name)
                                                    .font(.subheadline.weight(.medium))
                                            }
                                            CountryFlagNameChip(country: tx.recipientCountry)
                                            Text(activityDescriptorText(tx))
                                                .font(.caption2)
                                                .foregroundStyle(.secondary)
                                        }
                                        Spacer()
                                        VStack(alignment: .trailing, spacing: 6) {
                                            activityStatusBadge(for: tx)
                                            Text(formattedAmount(tx))
                                                .fontWeight(.semibold)
                                                .foregroundStyle(amountForeground(for: tx))
                                        }
                                    }
                                    if let note = tx.note, !note.isEmpty {
                                        Text(note)
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }
                                    if tx.isReturnedStatus {
                                        Label("This send did not complete. The collection from your funding method was released or refunded.", systemImage: "arrow.uturn.backward.circle.fill")
                                            .font(.caption2)
                                            .foregroundStyle(.orange)
                                    }
                                }
                                .padding(.vertical, 4)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .id(SectionAnchor.receipts)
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
            .navigationTitle("Receipts & Activity")
            .onAppear {
                guard !didApplyInitialFilter else { return }
                viewModel.filter = displayedFilters.contains(initialFilter) ? initialFilter : .all
                didApplyInitialFilter = true
            }
            .task { await viewModel.refresh(uid: user.uid) }
            .refreshable { await viewModel.refresh(uid: user.uid) }
            .sheet(item: $selectedDetailTransaction) { tx in
                TransactionActivityDetailSheet(transaction: tx)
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
    }

    @ViewBuilder
    private func dashboardHomeCard(proxy: ScrollViewProxy) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Overview")
                .font(.headline)

            Text(
                WalletProductReleasePolicy.isTransactionOnlyRelease ?
                    "Track App User, bank, and mobile-money transfers through their final status updates." :
                    "Track completed sends, receive activity, and status updates."
            )
                .font(.caption)
                .foregroundStyle(.secondary)

            HStack(spacing: 8) {
                dashboardMetric(value: "\(viewModel.items.count)", label: "All")
                if !WalletProductReleasePolicy.isTransactionOnlyRelease {
                    dashboardMetric(value: "\(depositCount)", label: "Top-ups")
                    dashboardMetric(value: "\(withdrawalCount)", label: "Cash-outs")
                }
                dashboardMetric(value: "\(appUserCount)", label: "App users")
                dashboardMetric(value: "\(mobileMoneyCount)", label: "Mobile")
                dashboardMetric(value: "\(bankAccountCount)", label: "Bank")
            }

            HStack(spacing: 8) {
                Button("Filter activity") {
                    withAnimation { proxy.scrollTo(SectionAnchor.filters, anchor: .top) }
                }
                .buttonStyle(.bordered)

                Button("Browse activity") {
                    withAnimation { proxy.scrollTo(SectionAnchor.receipts, anchor: .top) }
                }
                .buttonStyle(.bordered)
            }
        }
        .padding(.vertical, 2)
    }

    private var depositCount: Int {
        viewModel.items.filter(viewModel.isDeposit).count
    }

    private var withdrawalCount: Int {
        viewModel.items.filter(viewModel.isWithdrawal).count
    }

    private var mobileMoneyCount: Int {
        viewModel.items.filter(viewModel.isMobileMoney).count
    }

    private var bankAccountCount: Int {
        viewModel.items.filter(viewModel.isBankAccount).count
    }

    private var appUserCount: Int {
        viewModel.items.filter(viewModel.isAppUserTransfer).count
    }

    private var emptyStateMessage: String {
        switch viewModel.filter {
        case .all:
            return "No activity yet."
        case .deposit:
            return WalletProductReleasePolicy.isTransactionOnlyRelease ?
                "Add money history is coming soon." :
                "No top-up activity yet."
        case .withdrawals:
            return WalletProductReleasePolicy.isTransactionOnlyRelease ?
                "Withdraw history is coming soon." :
                "No cash-out activity yet."
        case .appUserTransfers:
            return "No app-user transfer activity yet."
        case .mobileMoney:
            return "No mobile money activity."
        case .bankAccount:
            return "No bank account transfer activity."
        }
    }

    private func filterTitle(_ option: WalletTransactionFilter) -> String {
        switch option {
        case .all:
            return "All (\(viewModel.items.count))"
        case .deposit:
            return "Top-ups (\(depositCount))"
        case .withdrawals:
            return "Cash-outs (\(withdrawalCount))"
        case .appUserTransfers:
            return "App User (\(appUserCount))"
        case .mobileMoney:
            return "Mobile Money (\(mobileMoneyCount))"
        case .bankAccount:
            return "Bank Account (\(bankAccountCount))"
        }
    }

    private var displayedFilters: [WalletTransactionFilter] {
        WalletProductReleasePolicy.isTransactionOnlyRelease ?
            [.all, .appUserTransfers, .mobileMoney, .bankAccount] :
            WalletTransactionFilter.allCases
    }

    @ViewBuilder
    private func dashboardMetric(value: String, label: String) -> some View {
        VStack(spacing: 2) {
            Text(value)
                .font(.subheadline.weight(.bold))
                .foregroundStyle(.primary)
            Text(label)
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 6)
        .background(
            RoundedRectangle(cornerRadius: 10)
                .fill(Color(.secondarySystemGroupedBackground))
        )
    }

    @ViewBuilder
    private func filterButton(_ title: String, filter: WalletTransactionFilter) -> some View {
        Button(title) {
            viewModel.filter = filter
        }
        .font(.caption.weight(.semibold))
        .foregroundStyle(viewModel.filter == filter ? Color.white : Color.primary)
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(
            Capsule(style: .continuous)
                .fill(viewModel.filter == filter ? Color.blue : Color(.secondarySystemGroupedBackground))
        )
        .overlay(
            Capsule(style: .continuous)
                .stroke(viewModel.filter == filter ? Color.blue : Color(.separator).opacity(0.35), lineWidth: 1)
        )
        .buttonStyle(.plain)
        .accessibilityAddTraits(viewModel.filter == filter ? .isSelected : [])
    }

    private func formattedAmount(_ item: WalletTransactionRecord) -> String {
        if item.isTransferFundingActivity {
            return String(format: "%.2f", abs(item.amount))
        }
        let sign = item.amount >= 0 ? "+" : "-"
        return "\(sign)\(String(format: "%.2f", abs(item.amount)))"
    }

    private func amountForeground(for item: WalletTransactionRecord) -> Color {
        if item.isTransferFundingActivity {
            return .secondary
        }
        return item.amount >= 0 ? .green : .red
    }

    private func activityDescriptorText(_ item: WalletTransactionRecord) -> String {
        var parts: [String] = [item.normalizedActivityTypeLabel]
        if let date = item.createdAt {
            parts.append(date.formatted(date: .abbreviated, time: .shortened))
        }
        return parts.joined(separator: " • ")
    }

    @ViewBuilder
    private func activityStatusBadge(for item: WalletTransactionRecord) -> some View {
        Text(item.normalizedPayoutStatusLabel)
            .font(.caption2.weight(.semibold))
            .foregroundStyle(activityStatusForeground(for: item))
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .background(
                Capsule()
                    .fill(activityStatusBackground(for: item))
            )
    }

    private func activityStatusForeground(for item: WalletTransactionRecord) -> Color {
        if item.isDeliveredStatus { return .green }
        if item.isReturnedStatus { return .orange }
        if item.isFailedStatus { return .red }
        if item.isPendingStatus { return .blue }
        return .secondary
    }

    private func activityStatusBackground(for item: WalletTransactionRecord) -> Color {
        if item.isDeliveredStatus { return Color.green.opacity(0.14) }
        if item.isReturnedStatus { return Color.orange.opacity(0.16) }
        if item.isFailedStatus { return Color.red.opacity(0.14) }
        if item.isPendingStatus { return Color.blue.opacity(0.12) }
        return Color(.tertiarySystemFill)
    }
}

/// Read-only receipt-style detail for a past transaction, built from fields already on the record.
struct TransactionActivityDetailSheet: View {
    let transaction: WalletTransactionRecord

    @Environment(\.dismiss) private var dismiss
    @State private var receiptExportURL: URL?
    @State private var receiptExportError: String?

    private var statusTint: Color {
        if transaction.isDeliveredStatus { return .green }
        if transaction.isReturnedStatus { return .orange }
        if transaction.isFailedStatus { return .red }
        if transaction.isPendingStatus { return .blue }
        return .secondary
    }

    private var statusIcon: String {
        if transaction.isDeliveredStatus { return "checkmark.circle.fill" }
        if transaction.isReturnedStatus { return "arrow.uturn.backward.circle.fill" }
        if transaction.isFailedStatus { return "xmark.circle.fill" }
        if transaction.isPendingStatus { return "clock.badge.checkmark.fill" }
        return "doc.text.fill"
    }

    private var amountText: String {
        let sign = transaction.isTransferFundingActivity ? "" : (transaction.amount >= 0 ? "+" : "-")
        return "\(sign)\(String(format: "%.2f", abs(transaction.amount)))"
    }

    private var amountForeground: Color {
        if transaction.isTransferFundingActivity {
            return .secondary
        }
        return transaction.amount >= 0 ? .green : .red
    }

    private var recipientName: String? {
        transaction.recipientName?.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var activityReference: String {
        transaction.payoutRequestId?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false ?
            transaction.payoutRequestId! :
            (transaction.collectionRequestId?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false ?
                transaction.collectionRequestId! :
                transaction.id)
    }

    private var activityPrintJobName: String {
        "SoftSolutions Activity \(activityReference)"
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    VStack(spacing: 10) {
                        Image(systemName: statusIcon)
                            .font(.system(size: 44))
                            .foregroundStyle(statusTint)

                        Text(AppErrorMapper.neutralizingPartnerNames(transaction.title))
                            .font(.title3.weight(.bold))
                            .multilineTextAlignment(.center)
                            .frame(maxWidth: .infinity)

                        Text(amountText)
                            .font(.title2.weight(.semibold))
                            .foregroundStyle(amountForeground)

                        Text(transaction.normalizedPayoutStatusLabel)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(statusTint)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(
                                Capsule()
                                    .fill(statusTint.opacity(0.12))
                            )
                    }
                    .frame(maxWidth: .infinity)

                    if recipientName != nil || CountryDirectory.countryDisplayLabel(forCountryName: transaction.recipientCountry) != nil {
                        detailSectionCard(title: "Recipient") {
                            HStack(spacing: 12) {
                                CountryFlagBadge(country: transaction.recipientCountry, size: 48)
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(recipientName ?? "Recipient")
                                        .font(.headline.weight(.semibold))
                                    CountryFlagNameChip(country: transaction.recipientCountry)
                                    if let phone = transaction.beneficiaryPhone?.trimmingCharacters(in: .whitespacesAndNewlines),
                                       !phone.isEmpty {
                                        Text(phone)
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }
                                }
                                Spacer(minLength: 0)
                            }
                        }
                    }

                    detailSectionCard(title: "Details") {
                        detailRow(label: "Type", value: transaction.normalizedActivityTypeLabel)
                        detailRow(label: "Status", value: transaction.normalizedPayoutStatusLabel)
                        if let date = transaction.createdAt {
                            detailRow(label: "Date", value: date.formatted(date: .abbreviated, time: .shortened))
                        }
                        if let source = transaction.source?.trimmingCharacters(in: .whitespacesAndNewlines), !source.isEmpty {
                            detailRow(label: "Source", value: source)
                        }
                        if let note = transaction.note?.trimmingCharacters(in: .whitespacesAndNewlines), !note.isEmpty {
                            detailRow(label: "Note", value: note)
                        }
                        if let reference = transaction.payoutRequestId?.trimmingCharacters(in: .whitespacesAndNewlines), !reference.isEmpty {
                            detailRow(label: "Reference", value: reference)
                        }
                    }

                    detailSectionCard(title: "Download") {
                        if let receiptExportURL {
                            ShareLink(item: receiptExportURL) {
                                Label("Download receipt PDF", systemImage: "square.and.arrow.down")
                                    .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.bordered)

                            Button {
                                WalletReceiptExportSupport.printPDF(
                                    at: receiptExportURL,
                                    jobName: activityPrintJobName
                                )
                            } label: {
                                Label("Print receipt", systemImage: "printer.fill")
                                    .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.bordered)
                        } else {
                            Button {
                                rebuildActivityReceiptExport()
                            } label: {
                                Label("Prepare receipt PDF", systemImage: "doc.badge.gearshape")
                                    .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.bordered)
                        }

                        if let receiptExportError {
                            Text(receiptExportError)
                                .font(.footnote)
                                .foregroundStyle(.orange)
                        }
                    }

                    if transaction.isReturnedStatus {
                        Label("This send did not complete. The collection from your funding method was released or refunded.", systemImage: "arrow.uturn.backward.circle.fill")
                            .font(.footnote.weight(.medium))
                            .foregroundStyle(.orange)
                            .padding(12)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .fill(Color.orange.opacity(0.10))
                            )
                    }
                }
                .padding(16)
            }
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
            .navigationTitle("Activity detail")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .task {
            rebuildActivityReceiptExport()
        }
    }

    private func rebuildActivityReceiptExport() {
        do {
            receiptExportURL = try WalletReceiptExportSupport.activityReceiptPDFURL(for: transaction)
            receiptExportError = nil
        } catch {
            receiptExportURL = nil
            receiptExportError = "Could not prepare receipt PDF: \(error.localizedDescription)"
        }
    }

    @ViewBuilder
    private func detailSectionCard<Content: View>(title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title)
                .font(.subheadline.weight(.semibold))
            content()
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(Color(.secondarySystemBackground))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .stroke(Color(.separator).opacity(0.45), lineWidth: 0.8)
        )
    }

    @ViewBuilder
    private func detailRow(label: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label)
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.body.weight(.semibold))
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
