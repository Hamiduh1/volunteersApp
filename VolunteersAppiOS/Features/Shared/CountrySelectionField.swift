import SwiftUI

struct CountryOptionBadge: Hashable {
    enum Tone: Hashable {
        case supported
        case notSupported
        case info
    }

    let title: String
    let tone: Tone

    var systemImage: String? {
        switch tone {
        case .supported: return "checkmark.seal.fill"
        case .notSupported: return "xmark.seal.fill"
        case .info: return "info.circle.fill"
        }
    }

    var tint: Color {
        switch tone {
        case .supported: return .mint
        case .notSupported: return .orange
        case .info: return .blue
        }
    }
}

struct CountrySelectionField: View {
    let title: String
    @Binding var selection: String
    let options: [String]
    var searchPrompt: String = "Search country"
    var emptyStateText: String = "No matching countries found."
    var badgeProvider: ((String) -> CountryOptionBadge?)? = nil

    @State private var showSheet = false

    var body: some View {
        Button {
            showSheet = true
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                Text(title)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)

                HStack(spacing: 8) {
                    if !selection.isEmpty {
                        Text(CountryDirectory.flagEmoji(forCountryName: selection))
                            .font(.body)
                    }
                    Text(selection.isEmpty ? "Select country" : selection)
                        .foregroundStyle(selection.isEmpty ? .secondary : .primary)
                        .multilineTextAlignment(.leading)
                    Spacer(minLength: 12)
                    Image(systemName: "magnifyingglass")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Color(.secondarySystemGroupedBackground))
                )
            }
        }
        .buttonStyle(.plain)
        .sheet(isPresented: $showSheet) {
            CountrySelectionSheet(
                title: title,
                selection: $selection,
                options: options,
                searchPrompt: searchPrompt,
                emptyStateText: emptyStateText,
                badgeProvider: badgeProvider
            )
        }
    }
}

private struct CountrySelectionSheet: View {
    let title: String
    @Binding var selection: String
    let options: [String]
    let searchPrompt: String
    let emptyStateText: String
    let badgeProvider: ((String) -> CountryOptionBadge?)?

    @Environment(\.dismiss) private var dismiss
    @State private var searchQuery = ""

    private var filteredOptions: [String] {
        let query = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return options }

        return options.filter { option in
            option.localizedCaseInsensitiveContains(query)
        }
    }

    var body: some View {
        NavigationStack {
            List {
                if filteredOptions.isEmpty {
                    Text(emptyStateText)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(filteredOptions, id: \.self) { option in
                        let badge = badgeProvider?(option)
                        Button {
                            selection = option
                            dismiss()
                        } label: {
                            HStack(spacing: 12) {
                                CountryFlagBadge(country: option, size: 32)
                                Text(option)
                                    .foregroundStyle(.primary)
                                if let badge {
                                    Label(badge.title, systemImage: badge.systemImage ?? "info.circle.fill")
                                        .font(.caption2.weight(.semibold))
                                        .foregroundStyle(badge.tint)
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 5)
                                        .background(
                                            Capsule(style: .continuous)
                                                .fill(badge.tint.opacity(0.14))
                                        )
                                        .overlay(
                                            Capsule(style: .continuous)
                                                .stroke(badge.tint.opacity(0.24), lineWidth: 1)
                                        )
                                        .accessibilityLabel(badge.title)
                                }
                                Spacer()
                                if option == selection {
                                    Image(systemName: "checkmark.circle.fill")
                                        .foregroundStyle(.blue)
                                }
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .searchable(text: $searchQuery, prompt: searchPrompt)
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }
}
