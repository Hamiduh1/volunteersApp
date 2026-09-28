import SwiftUI

struct EventDetailView: View {
    let eventId: String
    let user: AppSessionUser
    @StateObject private var viewModel = EventDetailViewModel()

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

                    if viewModel.isApplied {
                        surfaceCard(background: Color.green.opacity(0.10)) {
                            HStack(alignment: .top, spacing: 10) {
                                Image(systemName: "checkmark.seal.fill")
                                    .foregroundStyle(.green)
                                    .accessibilityHidden(true)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("Application submitted")
                                        .font(.headline)
                                    Text("Status: \((viewModel.application?.status ?? .unknown).displayTitle)")
                                        .font(.footnote)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer(minLength: 0)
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
        surfaceCard(background: .clear, padding: 0, shadow: false) {
            HStack(spacing: 10) {
                if viewModel.isApplied {
                    Label("Applied", systemImage: "checkmark.seal.fill")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.green)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                        .background(Color.green.opacity(0.10), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                } else {
                    Button {
                        Task { await viewModel.apply(eventId: eventId, user: user) }
                    } label: {
                        if viewModel.isApplying {
                            HStack {
                                Spacer()
                                ProgressView()
                                Spacer()
                            }
                            .frame(maxWidth: .infinity)
                        } else {
                            Text("Apply to event")
                                .font(.subheadline.weight(.semibold))
                                .frame(maxWidth: .infinity)
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.blue)
                    .disabled(viewModel.isApplying || (viewModel.event == nil))
                }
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
        let ownerFee = payment * 0.05
        let organizerNet = max(payment - ownerFee, 0)
        return String(format: "Ticket: $%.2f • Organizer receives $%.2f after 5%% owner fee", payment, organizerNet)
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
}
