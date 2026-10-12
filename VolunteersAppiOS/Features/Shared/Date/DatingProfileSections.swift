import SwiftUI

/// Lays chips out left to right, wrapping onto new lines.
struct DatingChipFlowLayout: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        var x: CGFloat = 0
        var y: CGFloat = 0
        var rowHeight: CGFloat = 0
        var widest: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > 0, x + size.width > maxWidth {
                y += rowHeight + spacing
                x = 0
                rowHeight = 0
            }
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
            widest = max(widest, x - spacing)
        }
        return CGSize(width: proposal.width ?? widest, height: y + rowHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX
        var y = bounds.minY
        var rowHeight: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > bounds.minX, x + size.width > bounds.maxX {
                y += rowHeight + spacing
                x = bounds.minX
                rowHeight = 0
            }
            subview.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
    }
}

struct DatingInterestChip: View {
    let title: String
    var isSelected = false
    var isShared = false

    var body: some View {
        HStack(spacing: 4) {
            if isShared {
                Image(systemName: "sparkles")
                    .font(.caption2.weight(.bold))
            }
            Text(title)
        }
        .font(.caption.weight(.semibold))
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .foregroundStyle(isSelected || isShared ? Color.white : Color.primary)
        .background(
            Capsule().fill(
                isSelected || isShared
                    ? AnyShapeStyle(LinearGradient(colors: [.pink, .purple.opacity(0.85)], startPoint: .leading, endPoint: .trailing))
                    : AnyShapeStyle(Color(.tertiarySystemFill))
            )
        )
    }
}

struct DatingInterestPickerSheet: View {
    @Bindable var viewModel: DateHubViewModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text("Pick up to \(DatingProfileCatalog.maxInterests). Shared interests are highlighted when people see your card.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)

                    DatingChipFlowLayout {
                        ForEach(DatingProfileCatalog.interests, id: \.self) { interest in
                            let selected = viewModel.profileInterests.contains(interest)
                            Button {
                                withAnimation(.snappy) { viewModel.toggleDatingInterest(interest) }
                                UISelectionFeedbackGenerator().selectionChanged()
                            } label: {
                                DatingInterestChip(title: interest, isSelected: selected)
                            }
                            .buttonStyle(.plain)
                            .disabled(!selected && viewModel.profileInterests.count >= DatingProfileCatalog.maxInterests)
                            .opacity(!selected && viewModel.profileInterests.count >= DatingProfileCatalog.maxInterests ? 0.45 : 1)
                            .accessibilityAddTraits(selected ? .isSelected : [])
                        }
                    }
                }
                .padding(16)
            }
            .navigationTitle("Interests \(viewModel.profileInterests.count)/\(DatingProfileCatalog.maxInterests)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}

struct DatingPromptCard: View {
    let prompt: DatingPrompt

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(prompt.question)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.secondary)
            Text(prompt.answer)
                .font(.system(.title3, design: .rounded, weight: .bold))
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(18)
        .background(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .fill(Color(.secondarySystemGroupedBackground))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .stroke(Color.pink.opacity(0.14), lineWidth: 1)
        )
    }
}
