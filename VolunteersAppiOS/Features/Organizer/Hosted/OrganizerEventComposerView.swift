import SwiftUI

struct OrganizerEventComposerView: View {
    let user: AppSessionUser
    let existingEvent: EventRecord?
    let onSaved: () -> Void
    @Environment(\.dismiss) private var dismiss
    @StateObject private var viewModel: OrganizerEventComposerViewModel

    init(
        user: AppSessionUser,
        existingEvent: EventRecord? = nil,
        onSaved: @escaping () -> Void
    ) {
        self.user = user
        self.existingEvent = existingEvent
        self.onSaved = onSaved
        _viewModel = StateObject(
            wrappedValue: OrganizerEventComposerViewModel(existingEvent: existingEvent)
        )
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    VStack(alignment: .leading, spacing: 10) {
                        Label("Launch a live-ready event", systemImage: "calendar.badge.plus")
                            .font(.headline.weight(.semibold))
                        Text("Paid events use the best live settlement lane for the organizer corridor. Event proceeds do not sit in an in-app organizer wallet.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)

                        HStack(spacing: 8) {
                            organizerPill("Paid events", icon: "dollarsign.circle.fill", tint: .orange)
                            organizerPill("Live routes", icon: "arrow.triangle.branch", tint: .blue)
                            organizerPill("No app custody", icon: "shield.checkered", tint: .green)
                        }
                    }
                    .padding(.vertical, 4)
                }

                if let status = viewModel.statusMessage, !status.isEmpty {
                    Section {
                        Text(status)
                            .font(.subheadline)
                            .foregroundStyle(.green)
                    }
                }

                Section("Basics") {
                    TextField("Title", text: $viewModel.title)
                    TextField("Description", text: $viewModel.description, axis: .vertical)
                        .lineLimit(3...6)
                    TextField("Category", text: $viewModel.category)
                    DatePicker("Date & Time", selection: $viewModel.eventDate, displayedComponents: [.date, .hourAndMinute])
                }

                Section("Venue") {
                    TextField("Location Name", text: $viewModel.locationName)
                    TextField("Address", text: $viewModel.locationAddress)
                }

                Section("Team Notes") {
                    TextField("Volunteer Requirements (optional)", text: $viewModel.requirements, axis: .vertical)
                        .lineLimit(2...5)
                    TextField("Contact Info (optional)", text: $viewModel.contactInfo)
                }

                Section("Capacity & Settlement") {
                    TextField("Volunteer Limit", text: $viewModel.volunteerLimitText)
                        .keyboardType(.numberPad)
                    TextField("Per Volunteer Rate (USD)", text: $viewModel.paymentText)
                        .keyboardType(.decimalPad)
                    NavigationLink {
                        PaymentMethodsView(user: user)
                    } label: {
                        Label("Open payment methods", systemImage: "creditcard.and.123")
                    }
                    Text("Use a live receive route that matches the organizer market. Business payouts stay available where Stripe is supported, and supported African corridors can use bank or mobile money routes for provider settlement.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Section {
                    Button {
                        Task {
                            let created = await viewModel.create(uid: user.uid)
                            if created {
                                onSaved()
                                dismiss()
                            }
                        }
                    } label: {
                        if viewModel.isSubmitting {
                            ProgressView()
                        } else {
                            Text(viewModel.isEditMode ? "Save Event" : "Publish Event")
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(viewModel.isSubmitting)
                }
            }
            .navigationTitle(viewModel.isEditMode ? "Edit Event" : "New Event")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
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
    private func organizerPill(_ title: String, icon: String, tint: Color) -> some View {
        HStack(spacing: 6) {
            Image(systemName: icon)
            Text(title)
        }
        .font(.caption.weight(.semibold))
        .foregroundStyle(tint)
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(
            Capsule()
                .fill(tint.opacity(0.12))
        )
    }
}
