import SwiftUI

struct EventDetailView: View {
    let eventId: String
    let user: AppSessionUser
    @StateObject private var viewModel = EventDetailViewModel()
    @EnvironmentObject private var deepLinkManager: DeepLinkManager
    @State private var showPaymentMethodChoice = false
    @State private var showWithdrawConfirm = false
    @State private var checkoutLink: BulletinCheckoutLink?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                headerCard

                if viewModel.isLoading {
                    surfaceCard {
                        HStack(spacing: 10) {
                            ProgressView()
                            Text("Loading event…")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                } else if let event = viewModel.event {
                    if let description = event.description?.trimmingCharacters(in: .whitespacesAndNewlines),
                       !description.isEmpty {
                        surfaceCard {
                            Text("About")
                                .font(.headline)
                            Text(description)
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                    }

                    surfaceCard {
                        Text("Details")
                            .font(.headline)
                        VStack(alignment: .leading, spacing: 8) {
                            Label(eventLocationText(event), systemImage: "mappin.and.ellipse")
                                .font(.subheadline.weight(.semibold))
                            Label(eventTicketText(event), systemImage: "ticket.fill")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                    }

                    if let live = viewModel.liveSession {
                        liveNowCard(live)
                    }

                    if let status = viewModel.statusMessage {
                        Label(status, systemImage: "checkmark.circle.fill")
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(.green)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(12)
                            .background(Color.green.opacity(0.10), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }

                    if viewModel.isApplied {
                        surfaceCard(background: applicationTint.opacity(0.10)) {
                            HStack(alignment: .top, spacing: 10) {
                                Image(systemName: applicationIcon)
                                    .foregroundStyle(applicationTint)
                                    .accessibilityHidden(true)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(applicationHeadline)
                                        .font(.headline)
                                    Text(applicationSubheadline)
                                        .font(.footnote)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer(minLength: 0)
                            }
                            if viewModel.canWithdraw {
                                Button(role: .destructive) {
                                    showWithdrawConfirm = true
                                } label: {
                                    Text(viewModel.isWithdrawing ? "Cancelling…" : "Cancel registration")
                                        .font(.subheadline.weight(.semibold))
                                }
                                .buttonStyle(.bordered)
                                .disabled(viewModel.isWithdrawing)
                            }
                        }
                    }
                } else {
                    surfaceCard {
                        Text("Event not found.")
                            .font(.headline)
                        Text("This event may have been removed or closed.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 12)
            .padding(.bottom, 28)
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
        .navigationTitle("Event")
        .navigationBarTitleDisplayMode(.inline)
        .task { await viewModel.load(eventId: eventId, user: user) }
        .refreshable { await viewModel.load(eventId: eventId, user: user) }
        .alert("Error", isPresented: Binding(
            get: { viewModel.errorMessage != nil },
            set: { if !$0 { viewModel.errorMessage = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(viewModel.errorMessage ?? "Unknown error")
        }
        .safeAreaInset(edge: .bottom) {
            applyBar
        }
        .onChange(of: viewModel.checkoutURL) { _, url in
            if let url { checkoutLink = BulletinCheckoutLink(url: url) }
        }
        .sheet(item: $checkoutLink, onDismiss: {
            Task { await viewModel.checkoutClosed(eventId: eventId, user: user) }
        }) { link in
            MarketplaceCheckoutSafariView(url: link.url)
                .ignoresSafeArea()
        }
        .confirmationDialog(
            "Cancel your registration?",
            isPresented: $showWithdrawConfirm,
            titleVisibility: .visible
        ) {
            Button("Cancel registration", role: .destructive) {
                Task { await viewModel.withdraw(eventId: eventId, user: user) }
            }
            Button("Keep my spot", role: .cancel) {}
        } message: {
            Text("Your spot goes back to other volunteers. You can register again while entries are open.")
        }
        .confirmationDialog(
            "Choose payment method",
            isPresented: $showPaymentMethodChoice,
            titleVisibility: .visible
        ) {
            Button(EventTicketFundingPreference.stripeCard.buttonTitle) {
                Task {
                    await viewModel.apply(
                        eventId: eventId,
                        user: user,
                        fundingPreference: .stripeCard
                    )
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("You'll pay securely by card in Stripe Checkout. Your spot is confirmed as soon as payment completes.")
        }
    }

    @ViewBuilder
    private var headerCard: some View {
        ZStack(alignment: .bottomLeading) {
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [
                            Color(red: 0.06, green: 0.18, blue: 0.34),
                            Color(red: 0.12, green: 0.35, blue: 0.62),
                            Color(red: 0.16, green: 0.52, blue: 0.78)
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 22, style: .continuous)
                        .stroke(Color.white.opacity(0.18), lineWidth: 1)
                )

            VStack(alignment: .leading, spacing: 8) {
                Text((viewModel.event?.title ?? "Event").trimmingCharacters(in: .whitespacesAndNewlines))
                    .font(.title3.weight(.bold))
                    .foregroundStyle(.white)
                if let event = viewModel.event {
                    Text(eventLocationText(event))
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.white.opacity(0.88))
                        .lineLimit(1)
                } else {
                    Text("Loading details…")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.white.opacity(0.82))
                }
            }
            .padding(16)
        }
        .shadow(color: Color.black.opacity(0.10), radius: 14, x: 0, y: 8)
    }

    @ViewBuilder
    private var applyBar: some View {
        let config = actionConfig
        surfaceCard(background: .clear, padding: 0, shadow: false) {
            HStack(spacing: 10) {
                Button {
                    if viewModel.actionState == .paymentPending {
                        Task { await viewModel.apply(eventId: eventId, user: user) }
                    } else if eventRequiresPayment {
                        showPaymentMethodChoice = true
                    } else {
                        Task { await viewModel.apply(eventId: eventId, user: user) }
                    }
                } label: {
                    if viewModel.isApplying {
                        HStack {
                            Spacer()
                            ProgressView()
                            Spacer()
                        }
                        .frame(maxWidth: .infinity)
                    } else {
                        Text(config.title)
                            .font(.subheadline.weight(.semibold))
                            .frame(maxWidth: .infinity)
                    }
                }
                .buttonStyle(.borderedProminent)
                .tint(config.tint)
                .disabled(!config.enabled || viewModel.isApplying || (viewModel.event == nil))
            }
            .padding(.horizontal, 16)
            .padding(.top, 10)
            .padding(.bottom, 10)
            .background(.ultraThinMaterial)
        }
    }

    private func eventLocationText(_ event: EventRecord) -> String {
        let raw = (event.locationName ?? event.locationAddress ?? "Location unavailable")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return raw.isEmpty ? "Location unavailable" : raw
    }

    private func eventTicketText(_ event: EventRecord) -> String {
        let payment = event.payment ?? event.eventFee
        guard let payment else { return "Ticket: Unknown" }
        if payment <= 0 { return "Ticket: Free" }
        if user.role.isStaff {
            return String(format: "Ticket: Staff free • Standard price $%.2f", payment)
        }
        return String(format: "Ticket: $%.2f • Paid by card through Stripe", payment)
    }

    @ViewBuilder
    private func liveNowCard(_ live: EventLiveSessionSummary) -> some View {
        surfaceCard(background: Color.red.opacity(0.10)) {
            HStack(spacing: 10) {
                Image(systemName: "dot.radiowaves.left.and.right")
                    .font(.headline)
                    .foregroundStyle(.red)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Live now")
                        .font(.headline)
                    Text("\(live.hostName) is streaming \(live.title) for registered guests.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }
            Button {
                deepLinkManager.openLiveSession(sessionId: live.id, hostId: live.hostId)
            } label: {
                Label("Watch live", systemImage: "play.fill")
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .tint(.red)
        }
    }

    private var applicationTint: Color {
        switch viewModel.actionState {
        case .paymentPending: return .orange
        case .applicationPending: return .blue
        case .rejected: return .red
        default: return .green
        }
    }

    private var applicationIcon: String {
        switch viewModel.actionState {
        case .paymentPending: return "creditcard.trianglebadge.exclamationmark"
        case .applicationPending: return "clock.fill"
        case .rejected: return "xmark.octagon.fill"
        default: return "checkmark.seal.fill"
        }
    }

    private var applyButtonTitle: String {
        guard let event = viewModel.event else { return "Apply to event" }
        let payment = event.payment ?? event.eventFee ?? 0
        if user.role.isStaff && payment > 0 {
            return "Apply to event free"
        }
        if payment > 0 {
            return "Choose payment"
        }
        return "Apply to event"
    }

    private var eventRequiresPayment: Bool {
        let payment = viewModel.event?.payment ?? viewModel.event?.eventFee ?? 0
        return payment > 0 && !user.role.isStaff
    }

    private var applicationHeadline: String {
        switch viewModel.actionState {
        case .approved:
            return viewModel.hasPaidTicket ? "Ticket confirmed" : "You're going"
        case .paymentPending:
            return "Payment not finished"
        case .applicationPending:
            return "Application received"
        case .rejected:
            return "Application closed"
        default:
            return "Application submitted"
        }
    }

    private var applicationSubheadline: String {
        let statusTitle = (viewModel.application?.status ?? .unknown).displayTitle
        if (viewModel.application?.paymentStatus ?? "").uppercased() == "COLLECTION_PENDING" {
            return "Status: \(statusTitle) • Waiting for payment approval on your phone."
        }
        switch viewModel.actionState {
        case .paymentPending:
            return "Your spot isn't held until payment completes. Continue payment or cancel."
        case .applicationPending:
            return "Status: \(statusTitle) • Waiting for organizer confirmation."
        case .approved:
            return "Status: \(statusTitle) • If the organizer streams this event, you can watch it here and in Live."
        default:
            return "Status: \(statusTitle)"
        }
    }

    @ViewBuilder
    private func surfaceCard(
        background: Color = Color(.secondarySystemBackground),
        padding: CGFloat = 14,
        shadow: Bool = true,
        @ViewBuilder content: () -> some View
    ) -> some View {
        VStack(alignment: .leading, spacing: 10) { content() }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(padding)
            .background(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(background)
                    .overlay(
                        RoundedRectangle(cornerRadius: 18, style: .continuous)
                            .stroke(Color.blue.opacity(0.10), lineWidth: background == .clear ? 0 : 1)
                    )
            )
            .shadow(color: shadow ? Color.black.opacity(0.06) : .clear, radius: shadow ? 10 : 0, x: 0, y: shadow ? 4 : 0)
    }

    private var actionConfig: (title: String, tint: Color, enabled: Bool) {
        switch viewModel.actionState {
        case .canApply:
            return (applyButtonTitle, .blue, true)
        case .paymentPending:
            return ("Continue payment", .orange, true)
        case .applicationPending:
            return ("Application received", .gray, false)
        case .approved:
            return (viewModel.hasPaidTicket ? "Ticket confirmed" : "You're going", .green, false)
        case .rejected:
            return ("Application closed", .red, false)
        case .eventFull:
            return ("Event full", .gray, false)
        case .eventClosed:
            return ("Event closed", .gray, false)
        case .checking:
            return ("Checking status...", .gray, false)
        }
    }
}
