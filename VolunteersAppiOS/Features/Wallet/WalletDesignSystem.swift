import SwiftUI

enum WalletDesign {
    static let cardCornerRadius: CGFloat = 16
    static let chipCornerRadius: CGFloat = 10
    static let appUserAccent = Color.blue
    static let mobileMoneyAccent = Color(red: 0.76, green: 0.62, blue: 0.21)
    static let sendAccent = Color(red: 0.96, green: 0.76, blue: 0.17)
}

struct WalletProgressRail: View {
    let steps: [String]
    let completedCount: Int
    let accent: Color

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            ForEach(Array(steps.enumerated()), id: \.offset) { index, title in
                HStack(spacing: 8) {
                    VStack(spacing: 6) {
                        ZStack {
                            Circle()
                                .fill(index < completedCount ? accent : Color(.systemFill))
                                .frame(width: 26, height: 26)
                            if index < completedCount {
                                Image(systemName: "checkmark")
                                    .font(.system(size: 11, weight: .bold))
                                    .foregroundStyle(.white)
                            } else {
                                Text("\(index + 1)")
                                    .font(.caption2.weight(.bold))
                                    .foregroundStyle(.secondary)
                            }
                        }
                        Text(title)
                            .font(.caption2.weight(index == min(completedCount, steps.count - 1) ? .semibold : .regular))
                            .foregroundStyle(index <= completedCount ? Color.primary : Color.secondary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                    }
                    .frame(maxWidth: .infinity)

                    if index < steps.count - 1 {
                        Rectangle()
                            .fill(index < completedCount ? accent.opacity(0.5) : Color(.systemFill))
                            .frame(height: 2)
                            .frame(maxWidth: .infinity)
                            .padding(.top, 12)
                    }
                }
            }
        }
        .padding(.vertical, 12)
        .padding(.horizontal, 10)
        .background(
            RoundedRectangle(cornerRadius: WalletDesign.cardCornerRadius, style: .continuous)
                .fill(Color(.secondarySystemGroupedBackground))
        )
        .overlay(
            RoundedRectangle(cornerRadius: WalletDesign.cardCornerRadius, style: .continuous)
                .stroke(Color(.separator).opacity(0.35), lineWidth: 0.8)
        )
    }
}

struct WalletLaneHeaderCard: View {
    let title: String
    let subtitle: String
    let icon: String
    let accent: Color
    let onChange: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(accent)
                .frame(width: 40, height: 40)
                .background(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(accent.opacity(0.12))
                )

            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 8)

            Button(action: onChange) {
                Text("Change")
                    .font(.caption.weight(.semibold))
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: WalletDesign.cardCornerRadius, style: .continuous)
                .fill(Color(.secondarySystemGroupedBackground))
        )
        .overlay(
            RoundedRectangle(cornerRadius: WalletDesign.cardCornerRadius, style: .continuous)
                .stroke(accent.opacity(0.16), lineWidth: 1)
        )
    }
}

struct WalletQuotePreviewCard: View {
    let youSendLine: String?
    let fxLine: String
    let recipientGetsLine: String
    let feeLine: String?
    let totalDebitLine: String
    let accent: Color

    init(
        youSendLine: String? = nil,
        fxLine: String,
        recipientGetsLine: String,
        feeLine: String?,
        totalDebitLine: String,
        accent: Color
    ) {
        self.youSendLine = youSendLine
        self.fxLine = fxLine
        self.recipientGetsLine = recipientGetsLine
        self.feeLine = feeLine
        self.totalDebitLine = totalDebitLine
        self.accent = accent
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("Live quote", systemImage: "chart.line.uptrend.xyaxis")
                .font(.caption.weight(.semibold))
                .foregroundStyle(accent)

            VStack(spacing: 8) {
                if let youSendLine, !youSendLine.isEmpty {
                    walletMetricRow(label: "You send", value: youSendLine, emphasized: true)
                }
                walletMetricRow(label: "Conversion rate", value: fxLine)
                walletMetricRow(label: "Estimated recipient amount", value: recipientGetsLine, emphasized: true, accent: accent)
                if let feeLine {
                    walletMetricRow(label: "Transfer fee", value: feeLine)
                }
                Divider()
                walletMetricRow(label: "Total you pay", value: totalDebitLine, emphasized: true, accent: accent)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: WalletDesign.chipCornerRadius, style: .continuous)
                .fill(Color(.tertiarySystemGroupedBackground))
        )
    }

    @ViewBuilder
    private func walletMetricRow(
        label: String,
        value: String,
        emphasized: Bool = false,
        accent: Color? = nil
    ) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(label)
                .font(emphasized ? .subheadline.weight(.semibold) : .caption)
                .foregroundStyle(.secondary)
            Spacer(minLength: 8)
            Text(value)
                .font(emphasized ? .subheadline.weight(.bold) : .caption.weight(.semibold))
                .foregroundStyle(accent ?? .primary)
                .multilineTextAlignment(.trailing)
        }
    }
}

struct WalletTransferStickyBar: View {
    let summaryTitle: String
    let summaryValue: String
    let supportingText: String?
    let actionTitle: String
    let actionSubtitle: String
    let accent: Color
    let isEnabled: Bool
    let isLoading: Bool
    let blockingMessage: String?
    let action: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            Divider()
            VStack(spacing: 10) {
                HStack(alignment: .firstTextBaseline) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(summaryTitle)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Text(summaryValue)
                            .font(.title3.weight(.bold))
                            .foregroundStyle(.primary)
                    }
                    Spacer(minLength: 12)
                    Image(systemName: "chevron.up.circle.fill")
                        .font(.title2)
                        .foregroundStyle(accent.opacity(isEnabled ? 1 : 0.35))
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(Color(.secondarySystemGroupedBackground))
                )

                if let blockingMessage, !isEnabled {
                    Text(blockingMessage)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                } else if let supportingText {
                    Text(supportingText)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }

                Button(action: action) {
                    VStack(spacing: 2) {
                        if isLoading {
                            ProgressView()
                        } else {
                            Text(actionTitle)
                                .font(.headline)
                            Text(actionSubtitle)
                                .font(.caption2)
                        }
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .tint(accent)
                .disabled(!isEnabled || isLoading)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .background(.bar)
        }
    }
}

struct WalletQuickActionPill: View {
    let title: String
    let icon: String
    let tint: Color
    let isPrimary: Bool

    var body: some View {
        Label(title, systemImage: icon)
            .font(.subheadline.weight(.semibold))
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 10)
            .padding(.horizontal, 8)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(isPrimary ? tint.opacity(0.16) : Color(.secondarySystemGroupedBackground))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(isPrimary ? tint.opacity(0.35) : Color(.separator).opacity(0.45), lineWidth: 1)
            )
            .foregroundStyle(isPrimary ? tint : .primary)
    }
}

/// Circular country flag badge used on recipient, receipt, and activity rows.
struct CountryFlagBadge: View {
    let country: String?
    var size: CGFloat = 44

    private var flag: String {
        CountryDirectory.flagEmoji(forCountryName: country)
    }

    var body: some View {
        Text(flag)
            .font(.system(size: size * 0.48))
            .frame(width: size, height: size)
            .background(
                Circle()
                    .fill(
                        LinearGradient(
                            colors: [
                                Color.blue.opacity(0.14),
                                Color.cyan.opacity(0.10)
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
            )
            .overlay(
                Circle()
                    .strokeBorder(Color.primary.opacity(0.06), lineWidth: 1)
            )
            .accessibilityLabel(CountryDirectory.countryDisplayLabel(forCountryName: country) ?? "Country")
    }
}

struct CountryFlagNameChip: View {
    let country: String?

    private var label: String? {
        CountryDirectory.countryDisplayLabel(forCountryName: country)
    }

    var body: some View {
        if let label, !label.isEmpty {
            HStack(spacing: 6) {
                Text(CountryDirectory.flagEmoji(forCountryName: label))
                    .font(.caption)
                Text(label)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(
                Capsule(style: .continuous)
                    .fill(Color(.tertiarySystemFill))
            )
        }
    }
}

/// Production-ready mobile-money recipient summary card.
struct MobileMoneyRecipientCard: View {
    let name: String
    let country: String?
    let network: String?
    let phone: String?
    let verificationStatus: String?
    /// Prefer the full server route state when it is available. A status alone
    /// is not enough when the provider has marked the route as no longer valid.
    var isRouteVerified: Bool? = nil
    /// A saved draft from a temporary route-resolution outage must not be
    /// labelled as a bad number or as a usable recipient.
    var isVerificationPending = false
    var isSelected: Bool = false
    var accent: Color = WalletDesign.mobileMoneyAccent
    var onEdit: (() -> Void)? = nil
    var onRemove: (() -> Void)? = nil
    var onChange: (() -> Void)? = nil

    private var detailLine: String {
        [network, phone]
            .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: " · ")
    }

    private var isVerified: Bool {
        isRouteVerified ?? BeneficiaryRecord.isServerVerifiedStatus(verificationStatus)
    }

    private var verificationLabel: String {
        if isRouteVerified != nil {
            if isVerified { return "Verified" }
            return isVerificationPending ? "Verification temporarily unavailable" : "Needs verification"
        }
        guard verificationStatus?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false else { return "" }
        if isVerified { return "Verified" }
        return isVerificationPending ? "Verification temporarily unavailable" : "Needs verification"
    }

    private func performDeferredAction(_ action: @escaping () -> Void) {
        DispatchQueue.main.async(execute: action)
    }

    var body: some View {
        HStack(alignment: .center, spacing: 14) {
            CountryFlagBadge(country: country, size: 52)

            VStack(alignment: .leading, spacing: 5) {
                Text(name)
                    .font(.body.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)

                CountryFlagNameChip(country: country)

                if !detailLine.isEmpty {
                    Text(detailLine)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }

                if !verificationLabel.isEmpty {
                    Label(
                        verificationLabel,
                        systemImage: isVerified ? "checkmark.shield.fill" :
                            (isVerificationPending ? "clock.badge.exclamationmark" : "exclamationmark.shield.fill")
                    )
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(isVerified ? Color.teal : Color.orange)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            trailingActions
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(
                    isSelected
                        ? accent.opacity(0.10)
                        : Color(.secondarySystemGroupedBackground)
                )
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(
                    isSelected ? accent.opacity(0.35) : Color.primary.opacity(0.06),
                    lineWidth: isSelected ? 1.5 : 1
                )
        )
        .contextMenu {
            if let onEdit {
                Button { performDeferredAction(onEdit) } label: {
                    Label("Edit recipient", systemImage: "pencil")
                }
            }
            if let onChange {
                Button { performDeferredAction(onChange) } label: {
                    Label("Change recipient", systemImage: "arrow.left.arrow.right")
                }
            }
            if let onRemove {
                Button(role: .destructive) { performDeferredAction(onRemove) } label: {
                    Label("Remove recipient", systemImage: "trash")
                }
            }
        }
    }

    @ViewBuilder
    private var trailingActions: some View {
        if onEdit != nil || onChange != nil || onRemove != nil {
            Menu {
                if let onEdit {
                    Button { performDeferredAction(onEdit) } label: {
                        Label("Edit info", systemImage: "pencil")
                    }
                }
                if let onChange {
                    Button { performDeferredAction(onChange) } label: {
                        Label("Change", systemImage: "arrow.left.arrow.right")
                    }
                }
                if let onRemove {
                    Button(role: .destructive) { performDeferredAction(onRemove) } label: {
                        Label("Remove", systemImage: "trash")
                    }
                }
            } label: {
                Image(systemName: "ellipsis.circle.fill")
                    .font(.title3)
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(.secondary)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("Recipient actions")
        } else if isSelected {
            Image(systemName: "checkmark.circle.fill")
                .font(.title3)
                .foregroundStyle(.green)
        }
    }
}

enum WalletFieldValidationTone {
    case error
    case warning
    case success

    var color: Color {
        switch self {
        case .error: return .red
        case .warning: return .orange
        case .success: return .green
        }
    }

    var icon: String {
        switch self {
        case .error: return "exclamationmark.circle.fill"
        case .warning: return "exclamationmark.triangle.fill"
        case .success: return "checkmark.circle.fill"
        }
    }
}

struct WalletFormFieldLabel: View {
    let title: String
    let icon: String
    var isRequired: Bool = false
    var accent: Color = WalletDesign.mobileMoneyAccent

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: icon)
                .font(.caption.weight(.semibold))
                .foregroundStyle(accent)
                .frame(width: 22, height: 22)
                .background(
                    Circle()
                        .fill(accent.opacity(0.12))
                )

            Text(title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.primary)

            if isRequired {
                Text("Required")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(accent)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(
                        Capsule(style: .continuous)
                            .fill(accent.opacity(0.12))
                    )
            }

            Spacer(minLength: 0)
        }
    }
}

struct WalletFormField: View {
    let title: String
    let icon: String
    let placeholder: String
    @Binding var text: String
    var hint: String? = nil
    var validationMessage: String? = nil
    var validationTone: WalletFieldValidationTone = .error
    var isRequired: Bool = false
    var accent: Color = WalletDesign.mobileMoneyAccent
    var keyboardType: UIKeyboardType = .default
    var textInputAutocapitalization: TextInputAutocapitalization = .sentences
    var autocorrectionDisabled: Bool = true
    var monospace: Bool = false
    var trailingAccessory: String? = nil
    var onTextChange: ((String) -> Void)? = nil

    @FocusState private var isFocused: Bool

    private var borderColor: Color {
        if validationMessage != nil {
            return validationTone.color.opacity(0.55)
        }
        if isFocused {
            return accent.opacity(0.55)
        }
        return Color(.separator).opacity(0.45)
    }

    private var fieldBackground: Color {
        isFocused ? accent.opacity(0.05) : Color(.secondarySystemGroupedBackground)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            WalletFormFieldLabel(
                title: title,
                icon: icon,
                isRequired: isRequired,
                accent: accent
            )

            HStack(spacing: 10) {
                TextField(placeholder, text: $text)
                    .focused($isFocused)
                    .keyboardType(keyboardType)
                    .textInputAutocapitalization(textInputAutocapitalization)
                    .autocorrectionDisabled(autocorrectionDisabled)
                    .font(monospace ? .body.monospaced() : .body)
                    .onChange(of: text) { _, newValue in
                        onTextChange?(newValue)
                    }

                if let trailingAccessory, !trailingAccessory.isEmpty {
                    Text(trailingAccessory)
                        .font(.caption2.weight(.semibold).monospacedDigit())
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(
                            Capsule(style: .continuous)
                                .fill(Color(.tertiarySystemFill))
                        )
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 12)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(fieldBackground)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(borderColor, lineWidth: isFocused || validationMessage != nil ? 1.2 : 0.8)
            )
            .animation(.easeInOut(duration: 0.16), value: isFocused)

            if let validationMessage, !validationMessage.isEmpty {
                Label(validationMessage, systemImage: validationTone.icon)
                    .font(.footnote)
                    .foregroundStyle(validationTone.color)
            } else if let hint, !hint.isEmpty {
                Text(hint)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
    }
}

struct WalletPhoneFormField: View {
    let title: String
    let dialCode: String
    @Binding var localNumber: String
    var hint: String? = nil
    var validationMessage: String? = nil
    var isRequired: Bool = true
    var accent: Color = WalletDesign.mobileMoneyAccent
    var onTextChange: ((String) -> Void)? = nil

    @FocusState private var isFocused: Bool

    private var borderColor: Color {
        if validationMessage != nil {
            return Color.red.opacity(0.55)
        }
        if isFocused {
            return accent.opacity(0.55)
        }
        return Color(.separator).opacity(0.45)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            WalletFormFieldLabel(
                title: title,
                icon: "phone.fill",
                isRequired: isRequired,
                accent: accent
            )

            HStack(spacing: 10) {
                Text(dialCode)
                    .font(.subheadline.weight(.semibold).monospacedDigit())
                    .foregroundStyle(accent)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 10)
                    .background(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(accent.opacity(0.12))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .stroke(accent.opacity(0.20), lineWidth: 0.8)
                    )

                TextField("Local number", text: $localNumber)
                    .focused($isFocused)
                    .keyboardType(.phonePad)
                    .font(.body.monospacedDigit())
                    .onChange(of: localNumber) { _, newValue in
                        onTextChange?(newValue)
                    }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(isFocused ? accent.opacity(0.05) : Color(.secondarySystemGroupedBackground))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(borderColor, lineWidth: isFocused || validationMessage != nil ? 1.2 : 0.8)
            )
            .animation(.easeInOut(duration: 0.16), value: isFocused)

            if let validationMessage, !validationMessage.isEmpty {
                Label(validationMessage, systemImage: "exclamationmark.circle.fill")
                    .font(.footnote)
                    .foregroundStyle(.red)
            } else if let hint, !hint.isEmpty {
                Text(hint)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
    }
}

struct WalletFormTextArea: View {
    let title: String
    let icon: String
    let placeholder: String
    @Binding var text: String
    var hint: String? = nil
    var validationMessage: String? = nil
    var validationTone: WalletFieldValidationTone = .error
    var isRequired: Bool = false
    var accent: Color = WalletDesign.mobileMoneyAccent
    var minLines: Int = 3
    var maxLines: Int = 6
    var onTextChange: ((String) -> Void)? = nil

    @FocusState private var isFocused: Bool

    private var borderColor: Color {
        if validationMessage != nil {
            return validationTone.color.opacity(0.55)
        }
        if isFocused {
            return accent.opacity(0.55)
        }
        return Color(.separator).opacity(0.45)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            WalletFormFieldLabel(
                title: title,
                icon: icon,
                isRequired: isRequired,
                accent: accent
            )

            TextField(placeholder, text: $text, axis: .vertical)
                .focused($isFocused)
                .lineLimit(minLines...maxLines)
                .textInputAutocapitalization(.words)
                .autocorrectionDisabled()
                .onChange(of: text) { _, newValue in
                    onTextChange?(newValue)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 12)
                .frame(minHeight: CGFloat(minLines) * 22 + 24, alignment: .topLeading)
                .background(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(isFocused ? accent.opacity(0.05) : Color(.secondarySystemGroupedBackground))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .stroke(borderColor, lineWidth: isFocused || validationMessage != nil ? 1.2 : 0.8)
                )
                .animation(.easeInOut(duration: 0.16), value: isFocused)

            if let validationMessage, !validationMessage.isEmpty {
                Label(validationMessage, systemImage: validationTone.icon)
                    .font(.footnote)
                    .foregroundStyle(validationTone.color)
            } else if let hint, !hint.isEmpty {
                Text(hint)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
    }
}

struct WalletPickerFormField: View {
    let title: String
    let icon: String
    let value: String
    let placeholder: String
    var hint: String? = nil
    var isRequired: Bool = false
    var accent: Color = WalletDesign.mobileMoneyAccent
    let action: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            WalletFormFieldLabel(
                title: title,
                icon: icon,
                isRequired: isRequired,
                accent: accent
            )

            Button(action: action) {
                HStack(spacing: 10) {
                    Text(value.isEmpty ? placeholder : value)
                        .font(.body)
                        .foregroundStyle(value.isEmpty ? .secondary : .primary)
                        .multilineTextAlignment(.leading)
                        .frame(maxWidth: .infinity, alignment: .leading)

                    Image(systemName: "chevron.up.chevron.down")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 12)
                .background(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(Color(.secondarySystemGroupedBackground))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .stroke(Color(.separator).opacity(0.45), lineWidth: 0.8)
                )
            }
            .buttonStyle(.plain)

            if let hint, !hint.isEmpty {
                Text(hint)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
    }
}
