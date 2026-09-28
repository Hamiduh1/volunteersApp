import SwiftUI

private enum WalletSecurityGateMode {
    case loading
    case setup
    case unlock
    case reset

    var title: String {
        switch self {
        case .loading:
            return WalletProductReleasePolicy.isTransactionOnlyRelease ?
                "Preparing Transfer Security" :
                "Preparing Wallet Security"
        case .setup:
            return WalletProductReleasePolicy.isTransactionOnlyRelease ?
                "Create Transfer Passcode" :
                "Create Wallet Passcode"
        case .unlock:
            return WalletProductReleasePolicy.isTransactionOnlyRelease ?
                "Unlock Transfers" :
                "Unlock Wallet"
        case .reset:
            return WalletProductReleasePolicy.isTransactionOnlyRelease ?
                "Reset Transfer Passcode" :
                "Reset Wallet Passcode"
        }
    }

    var subtitle: String {
        switch self {
        case .loading:
            return WalletProductReleasePolicy.isTransactionOnlyRelease ?
                "Checking your transfer security settings on this device." :
                "Checking your wallet security settings on this device."
        case .setup:
            return WalletProductReleasePolicy.isTransactionOnlyRelease ?
                "Add a 6-digit passcode before opening Transfers. This is an extra security layer for transfer access." :
                "Add a 6-digit passcode before opening Global Wallet. This is an extra security layer for wallet access."
        case .unlock:
            return WalletProductReleasePolicy.isTransactionOnlyRelease ?
                "Enter your transfer passcode before opening Transfers." :
                "Enter your wallet passcode before opening Global Wallet."
        case .reset:
            return WalletProductReleasePolicy.isTransactionOnlyRelease ?
                "Your device has been verified. Create a new 6-digit transfer passcode to continue." :
                "Your device has been verified. Create a new 6-digit wallet passcode to continue."
        }
    }
}

struct WalletSecurityGateView: View {
    let user: AppSessionUser
    let onUnlocked: () -> Void
    let onCancel: () -> Void

    @State private var mode: WalletSecurityGateMode = .loading
    @State private var setupPasscode = ""
    @State private var confirmPasscode = ""
    @State private var unlockPasscode = ""
    @State private var enableBiometrics = true
    @State private var biometricsAvailable = false
    @State private var biometricsEnabled = false
    @State private var biometricLabel = "Biometrics"
    @State private var deviceOwnerAuthAvailable = false
    @State private var didAttemptAutomaticBiometric = false
    @State private var setupDeviceVerificationComplete = false
    @State private var unlockLockedUntil: Date?
    @State private var isWorking = false
    @State private var errorMessage: String?
    @State private var statusMessage: String?
    @FocusState private var focusedPasscodeField: PasscodeField?

    private enum PasscodeField: Hashable {
        case setup
        case confirm
        case unlock
    }

    private let securityService = WalletSecurityService.shared

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 18) {
                    heroCard
                    contentCard
                    if let statusMessage, !statusMessage.isEmpty {
                        bannerCard(
                            systemImage: "checkmark.shield.fill",
                            tint: .green,
                            message: statusMessage
                        )
                    }
                    if let errorMessage, !errorMessage.isEmpty {
                        bannerCard(
                            systemImage: "exclamationmark.shield.fill",
                            tint: .orange,
                            message: errorMessage
                        )
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 16)
                .padding(.bottom, 28)
            }
            .background(
                LinearGradient(
                    colors: [
                        Color(.systemGroupedBackground),
                        Color.blue.opacity(0.08),
                        Color(.secondarySystemGroupedBackground).opacity(0.42)
                    ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
                .ignoresSafeArea()
            )
            .navigationTitle("Wallet Security")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Cancel") {
                        onCancel()
                    }
                }
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("Done") {
                        focusedPasscodeField = nil
                    }
                }
            }
            .task {
                await refreshSecurityStatus()
            }
            .onChange(of: unlockPasscode) { _, newValue in
                let normalized = securityService.normalizedPasscode(newValue)
                guard normalized != newValue else { return }
                // Defer so TextField is not rewritten in the same AttributeGraph transaction.
                Task { @MainActor in
                    unlockPasscode = normalized
                }
            }
            .onChange(of: setupPasscode) { _, newValue in
                let normalized = securityService.normalizedPasscode(newValue)
                guard normalized != newValue else { return }
                Task { @MainActor in
                    setupPasscode = normalized
                }
            }
            .onChange(of: confirmPasscode) { _, newValue in
                let normalized = securityService.normalizedPasscode(newValue)
                guard normalized != newValue else { return }
                Task { @MainActor in
                    confirmPasscode = normalized
                }
            }
        }
    }

    @ViewBuilder
    private var heroCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: "lock.shield.fill")
                    .font(.title2.weight(.semibold))
                    .foregroundStyle(.white)
                    .frame(width: 46, height: 46)
                    .background(
                        Circle()
                            .fill(Color.white.opacity(0.20))
                    )

                VStack(alignment: .leading, spacing: 5) {
                    Text(mode.title)
                        .font(.title3.weight(.bold))
                        .foregroundStyle(.white)
                    Text(mode.subtitle)
                        .font(.footnote)
                        .foregroundStyle(.white.opacity(0.88))
                        .fixedSize(horizontal: false, vertical: true)
                }

                Spacer(minLength: 0)
            }

            if biometricsAvailable {
                if biometricsEnabled {
                    Text(
                        WalletProductReleasePolicy.isTransactionOnlyRelease ?
                            "\(biometricLabel) can be used as a faster transfer check on this device." :
                            "\(biometricLabel) can be used as a faster wallet check on this device."
                    )
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.82))
                } else {
                    Text(
                        "\(biometricLabel) is available but currently off. You can turn it on below after verifying with \(biometricLabel), or keep using your passcode."
                    )
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.82))
                }
            } else {
                Text(
                    WalletProductReleasePolicy.isTransactionOnlyRelease ?
                        "Transfer access will rely on the transfer passcode on this device." :
                        "Wallet access will rely on the wallet passcode on this device."
                )
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.82))
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [
                            Color(red: 0.05, green: 0.18, blue: 0.34),
                            Color(red: 0.12, green: 0.33, blue: 0.63)
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
        )
        .overlay(
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .stroke(Color.white.opacity(0.18), lineWidth: 1)
        )
    }

    @ViewBuilder
    private var contentCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            switch mode {
            case .loading:
                HStack(spacing: 10) {
                    ProgressView()
                    Text(
                        WalletProductReleasePolicy.isTransactionOnlyRelease ?
                            "Loading transfer security…" :
                            "Loading wallet security…"
                    )
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            case .setup, .reset:
                setupContent
            case .unlock:
                unlockContent
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .fill(Color(.systemBackground))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .stroke(Color.blue.opacity(0.10), lineWidth: 1)
        )
    }

    @ViewBuilder
    private var setupContent: some View {
        Text(
            mode == .setup ?
                (WalletProductReleasePolicy.isTransactionOnlyRelease ? "Set a Transfer Passcode" : "Set a Wallet Passcode") :
                (WalletProductReleasePolicy.isTransactionOnlyRelease ? "Create a New Transfer Passcode" : "Create a New Wallet Passcode")
        )
            .font(.headline.weight(.semibold))

        if requiresInitialDeviceVerification && !setupDeviceVerificationComplete {
            VStack(alignment: .leading, spacing: 10) {
                Text("Verify Device Owner")
                    .font(.subheadline.weight(.semibold))

                Text(
                    WalletProductReleasePolicy.isTransactionOnlyRelease ?
                        "Before creating a transfer passcode, confirm device ownership with Face ID, Touch ID, or the iPhone passcode. This closes the loophole where someone with an already-open app could create their own transfer lock." :
                        "Before creating a wallet passcode, confirm device ownership with Face ID, Touch ID, or the iPhone passcode. This closes the loophole where someone with an already-open app could create their own wallet lock."
                )
                    .font(.caption)
                    .foregroundStyle(.secondary)

                if deviceOwnerAuthAvailable {
                    Button("Verify Device to Continue") {
                        Task {
                            await verifyDeviceOwnerForSetup()
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(isWorking)
                } else {
                    Text("Turn on an iPhone passcode (Settings > Face ID & Passcode), then return here to verify this device.")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.orange)
                    Button("Check Again") {
                        Task {
                            await refreshSecurityStatus()
                        }
                    }
                    .buttonStyle(.bordered)
                    .disabled(isWorking)
                }
            }
        }

        secureDigitField(
            title: "Passcode",
            text: $setupPasscode,
            field: .setup,
            placeholder: WalletProductReleasePolicy.isTransactionOnlyRelease ?
                "6-digit transfer passcode" :
                "6-digit wallet passcode"
        )
        .disabled(requiresInitialDeviceVerification && !setupDeviceVerificationComplete)

        secureDigitField(
            title: "Confirm passcode",
            text: $confirmPasscode,
            field: .confirm,
            placeholder: "Re-enter passcode"
        )
        .disabled(requiresInitialDeviceVerification && !setupDeviceVerificationComplete)

        if biometricsAvailable {
            Toggle(isOn: $enableBiometrics) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Use \(biometricLabel)")
                        .font(.subheadline.weight(.semibold))
                    Text(
                        WalletProductReleasePolicy.isTransactionOnlyRelease ?
                            "Allow a quicker transfer unlock on this device." :
                            "Allow a quicker wallet unlock on this device."
                    )
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .toggleStyle(.switch)
            .disabled(requiresInitialDeviceVerification && !setupDeviceVerificationComplete)
        }

        Text(
            WalletProductReleasePolicy.isTransactionOnlyRelease ?
                "This passcode protects transfer access only. Keep it different from codes you share with anyone else." :
                "This passcode protects wallet access only. Keep it different from codes you share with anyone else."
        )
            .font(.caption)
            .foregroundStyle(.secondary)

        Button(
            mode == .setup ?
                (WalletProductReleasePolicy.isTransactionOnlyRelease ? "Create Transfer Passcode" : "Create Wallet Passcode") :
                "Save New Passcode"
        ) {
            Task {
                await saveWalletPasscode()
            }
        }
        .buttonStyle(.borderedProminent)
        .disabled(!canSaveSetupPasscode || isWorking)

        if isWorking {
            ProgressView(
                WalletProductReleasePolicy.isTransactionOnlyRelease ?
                    "Saving transfer security…" :
                    "Saving wallet security…"
            )
                .font(.caption)
        }
    }

    @ViewBuilder
    private var unlockContent: some View {
        Text(
            WalletProductReleasePolicy.isTransactionOnlyRelease ?
                "Enter Transfer Passcode" :
                "Enter Wallet Passcode"
        )
            .font(.headline.weight(.semibold))

        if biometricsEnabled && biometricsAvailable {
            Button("Unlock with \(biometricLabel)") {
                Task {
                    await unlockWithBiometrics()
                }
            }
            .buttonStyle(.borderedProminent)
            .disabled(isWorking || isUnlockLocked)
        } else if biometricsAvailable {
            VStack(alignment: .leading, spacing: 8) {
                Text("\(biometricLabel) is off for transfer unlock on this device.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Button("Turn on \(biometricLabel)") {
                    Task {
                        await enableBiometricsFromUnlock()
                    }
                }
                .buttonStyle(.bordered)
                .disabled(isWorking || isUnlockLocked)
            }
        }

        secureDigitField(
            title: WalletProductReleasePolicy.isTransactionOnlyRelease ?
                "Transfer passcode" :
                "Wallet passcode",
            text: $unlockPasscode,
            field: .unlock,
            placeholder: WalletProductReleasePolicy.isTransactionOnlyRelease ?
                "6-digit transfer passcode" :
                "6-digit wallet passcode"
        )

        Text(
            WalletProductReleasePolicy.isTransactionOnlyRelease ?
                "Transfer access uses this extra security layer before recipients, payment methods, and receipts are shown." :
                "Wallet access uses this extra security layer before balances, transfers, and receipts are shown."
        )
            .font(.caption)
            .foregroundStyle(.secondary)

        if let unlockLockedUntil, unlockLockedUntil > Date() {
            Text(lockoutMessage(for: unlockLockedUntil))
                .font(.caption)
                .foregroundStyle(.orange)
        }

        Button(WalletProductReleasePolicy.isTransactionOnlyRelease ? "Open Transfers" : "Open Wallet") {
            Task {
                await unlockWithPasscode()
            }
        }
        .buttonStyle(.borderedProminent)
        .disabled(securityService.normalizedPasscode(unlockPasscode).count != 6 || isWorking || isUnlockLocked)

        if deviceOwnerAuthAvailable {
            Button(
                WalletProductReleasePolicy.isTransactionOnlyRelease ?
                    "Reset Transfer Passcode" :
                    "Reset Wallet Passcode"
            ) {
                Task {
                    await beginResetFlow()
                }
            }
            .buttonStyle(.bordered)
            .disabled(isWorking)
        }

        if isWorking {
            ProgressView("Verifying wallet access…")
                .font(.caption)
        }
    }

    @ViewBuilder
    private func secureDigitField(
        title: String,
        text: Binding<String>,
        field: PasscodeField,
        placeholder: String
    ) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)

            TextField(placeholder, text: text)
                .keyboardType(.numberPad)
                .textContentType(.oneTimeCode)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .focused($focusedPasscodeField, equals: field)
                .submitLabel(.done)
                .padding(.horizontal, 12)
                .padding(.vertical, 12)
                .background(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(Color(.secondarySystemGroupedBackground))
                )
                .accessibilityLabel(title)
        }
    }

    @ViewBuilder
    private func bannerCard(systemImage: String, tint: Color, message: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: systemImage)
                .foregroundStyle(tint)
            Text(message)
                .font(.footnote)
                .foregroundStyle(.primary)
            Spacer(minLength: 0)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(Color(.systemBackground))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(tint.opacity(0.16), lineWidth: 1)
        )
    }

    private var canSaveSetupPasscode: Bool {
        securityService.normalizedPasscode(setupPasscode).count == 6 &&
            securityService.normalizedPasscode(confirmPasscode).count == 6 &&
            securityService.normalizedPasscode(setupPasscode) == securityService.normalizedPasscode(confirmPasscode) &&
            (!requiresInitialDeviceVerification || setupDeviceVerificationComplete)
    }

    /// Setup always requires device-owner verification; a device without a passcode cannot create one.
    private var requiresInitialDeviceVerification: Bool {
        mode == .setup
    }

    private var isUnlockLocked: Bool {
        if let unlockLockedUntil {
            return unlockLockedUntil > Date()
        }
        return false
    }

    private func refreshSecurityStatus() async {
        let status = securityService.status(for: user.uid)
        biometricsAvailable = status.biometricsAvailable
        biometricsEnabled = status.biometricsEnabled
        biometricLabel = status.biometricLabel
        deviceOwnerAuthAvailable = status.deviceOwnerAuthenticationAvailable
        unlockLockedUntil = status.lockoutEndsAt
        enableBiometrics = status.biometricsAvailable ? status.biometricsEnabled || !status.hasPasscode : false
        let previousMode = mode
        mode = status.hasPasscode ? .unlock : .setup
        if mode == .setup, previousMode != .setup || !deviceOwnerAuthAvailable {
            setupDeviceVerificationComplete = false
        }

        if mode == .unlock,
           biometricsEnabled,
           biometricsAvailable,
           !didAttemptAutomaticBiometric,
           !isUnlockLocked {
            didAttemptAutomaticBiometric = true
            await unlockWithBiometrics(silentOnCancel: true)
        }
    }

    private func saveWalletPasscode() async {
        let normalizedSetup = securityService.normalizedPasscode(setupPasscode)
        let normalizedConfirm = securityService.normalizedPasscode(confirmPasscode)

        if requiresInitialDeviceVerification && !setupDeviceVerificationComplete {
            errorMessage = WalletProductReleasePolicy.isTransactionOnlyRelease ?
                "Verify the device owner before creating the transfer passcode." :
                "Verify the device owner before creating the wallet passcode."
            return
        }
        guard normalizedSetup.count == 6 else {
            errorMessage = WalletProductReleasePolicy.isTransactionOnlyRelease ?
                "Use a 6-digit numeric transfer passcode." :
                "Use a 6-digit numeric wallet passcode."
            return
        }
        guard normalizedSetup == normalizedConfirm else {
            errorMessage = "The passcodes do not match."
            return
        }

        isWorking = true
        errorMessage = nil
        statusMessage = nil

        do {
            try securityService.savePasscode(
                normalizedSetup,
                for: user.uid,
                biometricsEnabled: biometricsAvailable && enableBiometrics
            )
            securityService.markUnlockSessionActive(for: user.uid)
            statusMessage = mode == .setup
                ? (WalletProductReleasePolicy.isTransactionOnlyRelease ? "Transfer passcode created." : "Wallet passcode created.")
                : (WalletProductReleasePolicy.isTransactionOnlyRelease ? "Transfer passcode reset." : "Wallet passcode reset.")
            isWorking = false
            onUnlocked()
        } catch {
            isWorking = false
            errorMessage = mappedMessage(for: error)
        }
    }

    private func unlockWithPasscode() async {
        focusedPasscodeField = nil
        let normalized = securityService.normalizedPasscode(unlockPasscode)
        guard normalized.count == 6 else {
            errorMessage = WalletProductReleasePolicy.isTransactionOnlyRelease ?
                "Enter your 6-digit transfer passcode." :
                "Enter your 6-digit wallet passcode."
            return
        }
        if let unlockLockedUntil, unlockLockedUntil > Date() {
            errorMessage = lockoutMessage(for: unlockLockedUntil)
            return
        }

        isWorking = true
        errorMessage = nil
        statusMessage = nil

        switch securityService.verifyPasscodeAttempt(normalized, for: user.uid) {
        case .success:
            unlockPasscode = ""
            unlockLockedUntil = nil
            securityService.markUnlockSessionActive(for: user.uid)
            statusMessage = WalletProductReleasePolicy.isTransactionOnlyRelease ?
                WalletProductReleasePolicy.secureAccessUnlockedMessage :
                "Wallet unlocked."
            isWorking = false
            onUnlocked()
        case .failure(let remainingAttempts):
            unlockLockedUntil = nil
            let message = remainingAttempts > 0
                ? (WalletProductReleasePolicy.isTransactionOnlyRelease ?
                    "That transfer passcode is not correct. \(remainingAttempts) attempt\(remainingAttempts == 1 ? "" : "s") left before a temporary lock." :
                    "That wallet passcode is not correct. \(remainingAttempts) attempt\(remainingAttempts == 1 ? "" : "s") left before a temporary lock.")
                : (WalletProductReleasePolicy.isTransactionOnlyRelease ?
                    "That transfer passcode is not correct." :
                    "That wallet passcode is not correct.")
            // Apply error UI on the next turn so the passcode field / banner rebuild
            // cannot recurse into the parent NavigationLink AttributeGraph.
            await MainActor.run {
                isWorking = false
                errorMessage = message
                unlockPasscode = ""
            }
        case .locked(let until):
            await MainActor.run {
                isWorking = false
                unlockPasscode = ""
                unlockLockedUntil = until
                errorMessage = lockoutMessage(for: until)
            }
        }
    }

    private func enableBiometricsFromUnlock() async {
        guard biometricsAvailable else {
            errorMessage = "Face ID or Touch ID is not available on this device."
            return
        }
        if let unlockLockedUntil, unlockLockedUntil > Date() {
            errorMessage = lockoutMessage(for: unlockLockedUntil)
            return
        }

        isWorking = true
        errorMessage = nil
        statusMessage = nil
        defer { isWorking = false }

        do {
            try await securityService.authenticateWithBiometrics(
                reason: WalletProductReleasePolicy.isTransactionOnlyRelease ?
                    "Turn on \(biometricLabel) for transfer unlock" :
                    "Turn on \(biometricLabel) for wallet unlock"
            )
            securityService.setBiometricsEnabled(true, for: user.uid)
            biometricsEnabled = true
            statusMessage = WalletProductReleasePolicy.isTransactionOnlyRelease ?
                "\(biometricLabel) is now on for transfer unlock." :
                "\(biometricLabel) is now on for wallet unlock."
        } catch {
            errorMessage = mappedMessage(for: error)
        }
    }

    private func unlockWithBiometrics(silentOnCancel: Bool = false) async {
        if let unlockLockedUntil, unlockLockedUntil > Date() {
            if !silentOnCancel {
                errorMessage = lockoutMessage(for: unlockLockedUntil)
            }
            return
        }

        isWorking = true
        if !silentOnCancel {
            errorMessage = nil
            statusMessage = nil
        }

        do {
            try await securityService.authenticateWithBiometrics(
                reason: WalletProductReleasePolicy.isTransactionOnlyRelease ?
                    WalletProductReleasePolicy.secureAccessUnlockReason :
                    "Unlock Global Wallet"
            )
            securityService.markUnlockSessionActive(for: user.uid)
            statusMessage = WalletProductReleasePolicy.isTransactionOnlyRelease ?
                WalletProductReleasePolicy.secureAccessUnlockedMessage :
                "Wallet unlocked."
            isWorking = false
            onUnlocked()
        } catch {
            isWorking = false
            let message = mappedMessage(for: error)
            if silentOnCancel, message.lowercased().contains("verification was cancelled") {
                return
            }
            errorMessage = message
        }
    }

    private func beginResetFlow() async {
        isWorking = true
        errorMessage = nil
        statusMessage = nil
        defer { isWorking = false }

        do {
            try await securityService.authenticateWithDeviceOwnerCheck(
                reason: WalletProductReleasePolicy.isTransactionOnlyRelease ?
                    "Verify device owner before resetting the transfer passcode" :
                    "Verify device owner before resetting the wallet passcode"
            )
            setupPasscode = ""
            confirmPasscode = ""
            unlockPasscode = ""
            mode = .reset
            setupDeviceVerificationComplete = true
            statusMessage = WalletProductReleasePolicy.isTransactionOnlyRelease ?
                "Device verified. Create a new transfer passcode." :
                "Device verified. Create a new wallet passcode."
        } catch {
            errorMessage = mappedMessage(for: error)
        }
    }

    private func verifyDeviceOwnerForSetup() async {
        isWorking = true
        errorMessage = nil
        statusMessage = nil
        defer { isWorking = false }

        do {
            try await securityService.authenticateWithDeviceOwnerCheck(
                reason: WalletProductReleasePolicy.isTransactionOnlyRelease ?
                    "Verify device owner before creating a transfer passcode" :
                    "Verify device owner before creating a wallet passcode"
            )
            setupDeviceVerificationComplete = true
            statusMessage = WalletProductReleasePolicy.isTransactionOnlyRelease ?
                "Device verified. You can create the transfer passcode now." :
                "Device verified. You can create the wallet passcode now."
        } catch {
            errorMessage = mappedMessage(for: error)
        }
    }

    private func mappedMessage(for error: Error) -> String {
        if let localized = (error as? LocalizedError)?.errorDescription,
           !localized.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return localized
        }
        return error.localizedDescription.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? "Wallet security could not be completed."
            : error.localizedDescription
    }

    private func lockoutMessage(for date: Date) -> String {
        let relative = RelativeDateTimeFormatter()
        relative.unitsStyle = .full
        let absolute = DateFormatter()
        absolute.dateStyle = .none
        absolute.timeStyle = .short
        return "Wallet unlock is temporarily locked. Try again \(relative.localizedString(for: date, relativeTo: Date())) at \(absolute.string(from: date))."
    }
}
