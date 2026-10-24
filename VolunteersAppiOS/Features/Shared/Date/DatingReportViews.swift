import SwiftUI

enum DatingReportReason: String, CaseIterable, Identifiable {
    case fakeProfile = "Fake profile or scam"
    case inappropriatePhotos = "Inappropriate photos"
    case harassment = "Harassment or hate"
    case underage = "May be under 18"
    case spam = "Spam or selling"
    case other = "Something else"

    var id: String { rawValue }

    var systemImage: String {
        switch self {
        case .fakeProfile: return "person.crop.circle.badge.questionmark"
        case .inappropriatePhotos: return "photo.badge.exclamationmark"
        case .harassment: return "exclamationmark.bubble"
        case .underage: return "person.badge.shield.checkmark"
        case .spam: return "megaphone"
        case .other: return "ellipsis.circle"
        }
    }
}

enum DatingReportSource: String {
    case datingLoop = "ios_dating_loop_profile"
    case blindDate = "ios_blind_date_profile"

    var eventName: String {
        switch self {
        case .datingLoop: return "Dating Loop"
        case .blindDate: return "Blind Date"
        }
    }
}

struct DatingReportTarget: Identifiable {
    let uid: String
    let name: String
    let source: DatingReportSource

    var id: String { uid }
}

/// Report / Block entry point for a member sheet's toolbar.
struct DatingSafetyMenu: View {
    let name: String
    let isBlocked: Bool
    let onReport: () -> Void
    let onBlock: () -> Void

    @State private var confirmBlock = false

    var body: some View {
        Menu {
            Button(action: onReport) {
                Label("Report \(name)", systemImage: "flag")
            }
            if !isBlocked {
                Button(role: .destructive) {
                    confirmBlock = true
                } label: {
                    Label("Block \(name)", systemImage: "hand.raised")
                }
            }
        } label: {
            Image(systemName: "ellipsis.circle")
                .frame(minWidth: 44, minHeight: 44)
        }
        .accessibilityLabel("Safety options for \(name)")
        .confirmationDialog("Block \(name)?", isPresented: $confirmBlock, titleVisibility: .visible) {
            Button("Block", role: .destructive, action: onBlock)
        } message: {
            Text("They won't appear in Dating Loop or Blind Date, and they can't send you likes or chat requests.")
        }
    }
}

struct DatingReportSheet: View {
    let target: DatingReportTarget
    let isAlreadyBlocked: Bool
    let onSubmit: (_ reason: DatingReportReason, _ details: String, _ alsoBlock: Bool) async -> Bool

    @Environment(\.dismiss) private var dismiss
    @State private var reason: DatingReportReason?
    @State private var details = ""
    @State private var alsoBlock = true
    @State private var isSubmitting = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    ForEach(DatingReportReason.allCases) { option in
                        Button {
                            reason = option
                        } label: {
                            HStack {
                                Label(option.rawValue, systemImage: option.systemImage)
                                    .foregroundStyle(.primary)
                                Spacer()
                                if reason == option {
                                    Image(systemName: "checkmark")
                                        .foregroundStyle(.tint)
                                        .fontWeight(.semibold)
                                }
                            }
                            .contentShape(Rectangle())
                        }
                        .accessibilityAddTraits(reason == option ? .isSelected : [])
                    }
                } header: {
                    Text("Why are you reporting \(target.name)?")
                } footer: {
                    Text("Reports are confidential. \(target.name) won't know who reported them.")
                }

                Section("Anything else? (optional)") {
                    TextField("Add details that help us review", text: $details, axis: .vertical)
                        .lineLimit(3...6)
                        .onChange(of: details) { _, value in
                            if value.count > 1_000 { details = String(value.prefix(1_000)) }
                        }
                }

                if !isAlreadyBlocked {
                    Section {
                        Toggle("Also block \(target.name)", isOn: $alsoBlock)
                    }
                }
            }
            .navigationTitle("Report")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    if isSubmitting {
                        ProgressView()
                    } else {
                        Button("Submit") {
                            guard let reason else { return }
                            isSubmitting = true
                            Task {
                                let didSubmit = await onSubmit(reason, details, alsoBlock && !isAlreadyBlocked)
                                isSubmitting = false
                                if didSubmit { dismiss() }
                            }
                        }
                        .fontWeight(.semibold)
                        .disabled(reason == nil)
                    }
                }
            }
            .interactiveDismissDisabled(isSubmitting)
        }
    }
}
