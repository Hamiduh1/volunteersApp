import Foundation
import Combine
import UIKit
import StripePayments

struct PaymentMethodActionResult {
    let success: Bool
    let message: String
    let alreadyVerified: Bool

    init(success: Bool, message: String, alreadyVerified: Bool = false) {
        self.success = success
        self.message = message
        self.alreadyVerified = alreadyVerified
    }
}

enum StripePayoutDisplayKind: Hashable {
    case countryNotSupported
    case incompleteAccount
    case methodUnlinked
    case readyToWithdraw
    case topUpOnly
    case statusUnavailable
}

struct StripePayoutDisplayState {
    let kind: StripePayoutDisplayKind
    let label: String
    let message: String
    let actionTitle: String?
}

enum ReceiveRouteDisplayKind: Hashable {
    case ready
    case verify
    case saved
}

struct ReceiveRouteDisplayState {
    let kind: ReceiveRouteDisplayKind
    let label: String
    let message: String
}

@MainActor
final class PaymentMethodsViewModel: ObservableObject {
    @Published private(set) var methods: [PaymentMethodRecord] = []
    @Published private(set) var payoutStatus: PayoutSetupStatusRecord?
    @Published private(set) var profileCountry: String?
    @Published private(set) var liveMobileMoneyCountries: [String] = MobileMoneyCountryProfile.liveCorridorCountries
    @Published var isLoading = false
    @Published var isWorking = false
    @Published var errorMessage: String?
    @Published var statusMessage: String?
    @Published var onboardingUrl = ""

    private let repository = PaymentsRepository()
    private let walletRepository = GlobalWalletRepository()
    private var currentUserId = ""

    /// Set synchronously from the view so add / refresh flows never run with an empty uid before
    /// async `refresh` completes (avoids Firestore `users/` + empty document id failures).
    func adoptLoggedInUser(_ user: AppSessionUser) {
        currentUserId = user.uid
    }

    var cardMethods: [PaymentMethodRecord] {
        methods.filter { isCardType($0) }
    }

    var bankMethods: [PaymentMethodRecord] {
        methods.filter { isBankType($0) }
    }

    var mobileMoneyMethods: [PaymentMethodRecord] {
        methods.filter { normalizedType($0) == "MOBILE_MONEY" }
    }

    var shouldShowPayoutSetupCard: Bool {
        stripePayoutSetupAllowedForCurrentUser && !shouldPreferRegionalPayoutSetupOnly
    }

    var receiveMoneySummary: String {
        let readyBankCount = bankMethods.filter { isReceiveRouteReady($0) }.count
        let readyMobileCount = mobileMoneyMethods.filter { isReceiveRouteReady($0) }.count

        switch (readyBankCount, readyMobileCount) {
        case let (banks, mobile) where banks > 0 && mobile > 0:
            return "Direct transfers arrive through your saved bank or mobile-money routes. Charge-ready cards can fund Send Money (including mobile money payouts); cards also support Stripe withdrawals and checkout."
        case let (banks, _) where banks > 0:
            return "Your saved bank routes are ready for supported direct transfers. Charge-ready cards can also fund Send Money."
        case let (_, mobile) where mobile > 0:
            return "Your verified mobile-money routes are ready for supported receive. Charge-ready cards are the preferred way to fund mobile money payouts."
        default:
            return "Save a bank or verified mobile-money route to receive. Add a charge-ready card, a verified US bank (ACH), or mobile money to fund Send Money."
        }
    }

    func shouldShowPayoutControls(for method: PaymentMethodRecord) -> Bool {
        if !stripePayoutSetupAllowedForCurrentUser && !methodHasStripePayoutFootprint(method) {
            return false
        }
        return !shouldSuppressStripePayoutState(for: method)
    }

    private func isCardType(_ method: PaymentMethodRecord) -> Bool {
        normalizedType(method) == "CARD"
    }

    private func isBankType(_ method: PaymentMethodRecord) -> Bool {
        let type = normalizedType(method)
        if type == "BANK" { return true }
        if type.contains("BANK") { return true } // e.g. BANK_ACCOUNT, US_BANK_ACCOUNT
        if type.contains("ACCOUNT") && type.contains("US") { return true }
        return false
    }

    var payoutSetupPrimaryActionTitle: String? {
        guard shouldShowPayoutSetupCard else { return nil }
        return payoutOverviewState.actionTitle
    }

    var payoutSetupSummaryMessage: String? {
        guard shouldShowPayoutSetupCard else { return nil }
        return payoutOverviewState.message
    }

    var payoutOverviewState: StripePayoutDisplayState {
        guard let payoutStatus else {
            return StripePayoutDisplayState(
                kind: .statusUnavailable,
                label: "Status Unavailable",
                message: "Seller payout status is unavailable right now. Refresh to load the latest details.",
                actionTitle: nil
            )
        }

        let topUpOnlyCount = payoutCount(for: .topUpOnly)
        let fundingReadyLabel = WalletProductReleasePolicy.presentsAsPassThroughTransfers ? "funding ready" : "top-up ready"
        let fundingOnlyLabel = WalletProductReleasePolicy.presentsAsPassThroughTransfers ? "funding only" : "top-up only"
        guard payoutStatus.payoutsEnabled else {
            let message: String
            if !payoutStatus.currentlyDue.isEmpty {
                let requirementList = formattedRequirementList(from: payoutStatus.currentlyDue)
                if topUpOnlyCount > 0 {
                    message = "Continue seller setup. Stripe still needs a supported seller payout destination: \(requirementList). \(topUpOnlyCount) saved \(topUpOnlyCount == 1 ? "method is" : "methods are") already \(fundingReadyLabel)."
                } else {
                    message = "Continue seller setup. Your seller payout account still needs: \(requirementList)."
                }
            } else if payoutStatus.detailsSubmitted {
                if topUpOnlyCount > 0 {
                    message = "Your seller payout details were submitted, but Stripe still does not have a supported payout destination. \(topUpOnlyCount) saved \(topUpOnlyCount == 1 ? "method is" : "methods are") \(fundingOnlyLabel)."
                } else {
                    message = "Seller setup is still pending while your payout account is reviewed or waits for final requirements to clear."
                }
            } else if payoutStatus.hasAccount {
                if topUpOnlyCount > 0 {
                    message = "Your seller payout account exists, but commerce payouts stay blocked until you add a supported payout destination. \(topUpOnlyCount) saved \(topUpOnlyCount == 1 ? "method is" : "methods are") still \(fundingOnlyLabel)."
                } else {
                    message = "Your seller payout account exists, but commerce payouts stay blocked until the remaining setup details are completed."
                }
            } else {
                message = "Create your seller payout account before adding a payout destination for commerce earnings."
            }

            return StripePayoutDisplayState(
                kind: .incompleteAccount,
                label: "Continue Seller Setup",
                message: message,
                actionTitle: "Continue Seller Setup"
            )
        }

        let readyCount = payoutCount(for: .readyToWithdraw)
        let unlinkedCount = payoutCount(for: .methodUnlinked)
        let unsupportedCount = payoutCount(for: .countryNotSupported)

        if readyCount > 0 {
            var message = "Seller payout is ready to \(readyCount) linked \(readyCount == 1 ? "method" : "methods")."
            if unlinkedCount > 0 {
                message += " \(unlinkedCount) saved \(unlinkedCount == 1 ? "method still needs linking" : "methods still need linking")."
            } else if topUpOnlyCount > 0 {
                message += " \(topUpOnlyCount) saved \(topUpOnlyCount == 1 ? "method is" : "methods are") still \(fundingOnlyLabel)."
            } else if unsupportedCount > 0 {
                message += " \(unsupportedCount) saved \(unsupportedCount == 1 ? "method is" : "methods are") in an unsupported payout country."
            }

            return StripePayoutDisplayState(
                kind: .readyToWithdraw,
                label: "Seller Payout Ready",
                message: message,
                actionTitle: nil
            )
        }

        if unlinkedCount > 0 {
            var message = "Seller setup is complete. Add a payout destination in the hosted seller setup for commerce earnings."
            if topUpOnlyCount > 0 {
                message += " \(topUpOnlyCount) saved \(topUpOnlyCount == 1 ? "method is" : "methods are") \(fundingReadyLabel) but not payout-ready yet."
            }
            if unsupportedCount > 0 {
                message += " \(unsupportedCount) saved \(unsupportedCount == 1 ? "method is" : "methods are") in an unsupported payout country."
            }

            return StripePayoutDisplayState(
                kind: .methodUnlinked,
                label: "Seller Setup Needed",
                message: message,
                actionTitle: nil
            )
        }

        if topUpOnlyCount > 0 {
            return StripePayoutDisplayState(
                kind: .topUpOnly,
                label: "Funding Only",
                message: topUpOnlyOverviewMessage(count: topUpOnlyCount),
                actionTitle: nil
            )
        }

        if unsupportedCount > 0 {
            return StripePayoutDisplayState(
                kind: .countryNotSupported,
                label: "Country Not Supported",
                message: "Seller setup is complete, but the payout destination country is not supported. Add a supported payout destination in the hosted seller setup.",
                actionTitle: nil
            )
        }

        return StripePayoutDisplayState(
            kind: .methodUnlinked,
            label: "Seller Setup Needed",
            message: "Seller setup is complete. Manage the payout destination in the hosted Stripe seller setup.",
            actionTitle: nil
        )
    }

    func payoutCount(for kind: StripePayoutDisplayKind) -> Int {
        guard shouldShowPayoutSetupCard else { return 0 }
        return     methods.compactMap { payoutDisplayState(for: $0)?.kind }
            .filter { $0 == kind }
            .count
    }

    func refresh(user: AppSessionUser) async {
        adoptLoggedInUser(user)
        isLoading = true
        errorMessage = nil
        statusMessage = nil
        defer { isLoading = false }

        do {
            _ = try await loadLatestState(for: user, toleratePayoutStatusFailure: true)
        } catch {
            errorMessage = AppErrorMapper.message(from: error)
        }
    }

    func refreshPayoutStatus(user: AppSessionUser, showStatusMessage: Bool = true) async {
        adoptLoggedInUser(user)
        isWorking = true
        errorMessage = nil
        if showStatusMessage {
            statusMessage = nil
        }
        defer { isWorking = false }

        do {
            let payoutStatusError = try await loadLatestState(for: user, toleratePayoutStatusFailure: true)
            let syncedMethodCount = payoutStatusError == nil ? await syncConnectPayoutMethodsIfAvailable() : nil
            let afriexSync = await syncAfriexPayoutMethodsIfAvailable()
            if showStatusMessage {
                if payoutStatusError != nil {
                    statusMessage = paymentMethodsRefreshMessage(
                        base: "Payment methods refreshed, but payout status is temporarily unavailable right now.",
                        afriexSync: afriexSync
                    )
                } else {
                    statusMessage = paymentMethodsRefreshMessage(
                        base: payoutStatusMessageAfterManualRefresh(syncedMethodCount: syncedMethodCount),
                        afriexSync: afriexSync
                    )
                }
            }
        } catch {
            errorMessage = AppErrorMapper.message(from: error)
        }
    }

    func handleStripeConnectRedirect(
        user: AppSessionUser,
        outcome: StripeConnectRedirectOutcome
    ) async {
        onboardingUrl = ""
        adoptLoggedInUser(user)
        isWorking = true
        errorMessage = nil
        statusMessage = nil
        defer { isWorking = false }

        do {
            let payoutStatusError = try await loadLatestState(for: user, toleratePayoutStatusFailure: true)

            if payoutStatusError != nil {
                statusMessage = "Setup returned to the app, but payout status is temporarily unavailable right now. Refresh again in a moment."
                return
            }

            let syncedMethodCount = await syncConnectPayoutMethodsIfAvailable()
            let syncedMethodMessage: String = {
                guard let syncedMethodCount else { return "" }
                if syncedMethodCount == 0 {
                    return " Stripe has not reported a payout destination yet."
                }
                return " Updated \(syncedMethodCount) Stripe payout \(syncedMethodCount == 1 ? "method" : "methods")."
            }()

            switch outcome {
            case .refreshRequired:
                if payoutStatus?.payoutsEnabled == true {
                    statusMessage = payoutOverviewState.message + syncedMethodMessage
                } else {
                    statusMessage = "Seller setup asked for a refreshed payout session. Continue Seller Setup again to finish the remaining account steps."
                }
            case .failure:
                if payoutStatus?.payoutsEnabled == true {
                    statusMessage = payoutOverviewState.message + syncedMethodMessage
                } else {
                    errorMessage = "Setup returned before payout setup finished. Review the account status below and continue setup again if needed."
                }
            case .returned, .success:
                if payoutStatus?.payoutsEnabled == true {
                    statusMessage = "Payout setup is complete. " + payoutOverviewState.message + syncedMethodMessage
                } else if payoutStatus?.detailsSubmitted == true {
                    statusMessage = "Your payout details were received. Payouts remain blocked until the account review completes or any final requirements are cleared." + syncedMethodMessage
                } else if payoutStatus?.hasAccount == true {
                    statusMessage = "Payout setup returned, but more account information is still needed before payouts can be enabled."
                } else {
                    errorMessage = "Payout setup returned, but the payout account could not be confirmed yet. Try the setup again."
                }
            }
        } catch {
            errorMessage = AppErrorMapper.message(from: error)
        }
    }

    func startPayoutSetup() async {
        isWorking = true
        errorMessage = nil
        statusMessage = nil
        defer { isWorking = false }
        do {
            try await repository.createConnectAccount()
            onboardingUrl = try await repository.createOnboardingLink()
            payoutStatus = try? await repository.fetchPayoutStatus()
            statusMessage = onboardingUrl.isEmpty ? "Payout setup started." : nil
        } catch {
            errorMessage = AppErrorMapper.message(from: error)
        }
    }

    func createOnboardingLink() async {
        isWorking = true
        errorMessage = nil
        statusMessage = nil
        defer { isWorking = false }
        do {
            onboardingUrl = try await repository.createOnboardingLink()
            if onboardingUrl.isEmpty {
                errorMessage = "Onboarding URL was not returned."
            } else {
                statusMessage = "Onboarding link generated."
            }
        } catch {
            errorMessage = AppErrorMapper.message(from: error)
        }
    }

    /// Clears saved Stripe Connect / payout linking data so a fresh test-mode setup can be created.
    func resetPayoutSetup() async {
        guard !currentUserId.isEmpty else {
            errorMessage = "Please wait for the screen to finish loading, then try again."
            return
        }

        isWorking = true
        errorMessage = nil
        statusMessage = nil
        defer { isWorking = false }

        do {
            let message = try await repository.resetPayoutSetup(resetStripeCustomer: true)
            onboardingUrl = ""
            methods = try await repository.fetchPaymentMethods(uid: currentUserId)
            payoutStatus = try await repository.fetchPayoutStatus()
            statusMessage = message
        } catch {
            errorMessage = AppErrorMapper.message(from: error)
        }
    }

    /// Shown when payout setup may have stale Stripe Connect data (refresh does not clear Firestore ids).
    var canResetPayoutSetup: Bool {
        guard shouldShowPayoutSetupCard else { return false }
        return payoutStatus?.hasAccount == true
            || payoutStatus?.detailsSubmitted == true
            || payoutOverviewState.kind == .incompleteAccount
            || methods.contains { method in
                let type = normalizedType(method)
                guard type == "CARD" || type == "BANK" else { return false }
                return method.externalAccountId?.isEmpty == false
                    || method.requiresPayoutSetup == true
            }
    }

    private func loadLatestState(
        for user: AppSessionUser,
        toleratePayoutStatusFailure: Bool = false
    ) async throws -> String? {
        adoptLoggedInUser(user)
        async let methodsTask = repository.fetchPaymentMethods(uid: user.uid)
        async let countryTask = repository.fetchUserProfileCountry(uid: user.uid)
        async let liveCountriesTask = walletRepository.fetchSupportedRemittanceCountries()
        methods = try await methodsTask
        profileCountry = try? await countryTask
        liveMobileMoneyCountries = (try? await liveCountriesTask) ?? MobileMoneyCountryProfile.liveCorridorCountries

        do {
            payoutStatus = try await repository.fetchPayoutStatus()
            return nil
        } catch {
            payoutStatus = nil
            if toleratePayoutStatusFailure {
                return AppErrorMapper.message(from: error)
            }
            throw error
        }
    }

    private func reloadLocalMethodAndPayoutState() async throws {
        guard !currentUserId.isEmpty else { return }
        async let methodsTask = repository.fetchPaymentMethods(uid: currentUserId)
        async let countryTask = repository.fetchUserProfileCountry(uid: currentUserId)
        methods = try await methodsTask
        profileCountry = try? await countryTask
        payoutStatus = try? await repository.fetchPayoutStatus()
    }

    /// Stripe-hosted onboarding can add a destination directly to the connected account.
    /// Mirror only that provider-confirmed destination; never infer one from a funding method.
    private func syncConnectPayoutMethodsIfAvailable() async -> Int? {
        guard payoutStatus?.hasAccount == true else { return 0 }
        do {
            let count = try await repository.syncConnectPayoutMethods()
            methods = try await repository.fetchPaymentMethods(uid: currentUserId)
            return count
        } catch {
            return nil
        }
    }

    private func syncAfriexPayoutMethodsIfAvailable(
        paymentMethodId: String? = nil
    ) async -> AfriexPayoutMethodSyncResult? {
        do {
            let result = try await repository.syncAfriexPayoutMethods(paymentMethodId: paymentMethodId)
            methods = try await repository.fetchPaymentMethods(uid: currentUserId)
            return result
        } catch {
            return nil
        }
    }

    func syncAfriexPayoutRoute(methodId: String? = nil) async -> PaymentMethodActionResult {
        let cleanMethodId = methodId?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        isWorking = true
        defer { isWorking = false }

        do {
            let result = try await repository.syncAfriexPayoutMethods(
                paymentMethodId: cleanMethodId.isEmpty ? nil : cleanMethodId
            )
            methods = try await repository.fetchPaymentMethods(uid: currentUserId)
            if result.syncedCount > 0 {
                return PaymentMethodActionResult(success: true, message: "Receive route verified and synced.")
            }
            if result.failedCount > 0 {
                return PaymentMethodActionResult(
                    success: false,
                    message: result.message.isEmpty ? "Provider activation is still pending for this route." : result.message
                )
            }
            return PaymentMethodActionResult(success: true, message: result.message)
        } catch {
            return PaymentMethodActionResult(success: false, message: AppErrorMapper.message(from: error))
        }
    }

    private func paymentMethodsRefreshMessage(
        base: String,
        afriexSync: AfriexPayoutMethodSyncResult?
    ) -> String {
        guard let afriexSync else { return base }
        if afriexSync.syncedCount > 0 {
            let suffix = afriexSync.syncedCount == 1 ? "route" : "routes"
            return "\(base) Verified \(afriexSync.syncedCount) Afriex receive \(suffix)."
        }
        if afriexSync.failedCount > 0 {
            return "\(base) One or more Afriex receive routes still need provider verification."
        }
        return base
    }

    private func applyImmediatePayoutLinkState(
        paymentMethodId: String,
        externalAccountId: String?
    ) {
        guard let externalAccountId = externalAccountId?.trimmingCharacters(in: .whitespacesAndNewlines),
              !externalAccountId.isEmpty else { return }
        guard let index = methods.firstIndex(where: {
            self.methodId($0) == paymentMethodId || $0.id?.trimmingCharacters(in: .whitespacesAndNewlines) == paymentMethodId
        }) else { return }

        var method = methods[index]
        method.externalAccountId = externalAccountId
        method.requiresPayoutSetup = false
        if payoutStatus?.payoutsEnabled == true {
            method.payoutReady = true
        }
        methods[index] = method
    }

    private func payoutStatusMessageAfterManualRefresh(syncedMethodCount: Int?) -> String {
        guard shouldShowPayoutSetupCard else {
            return "Payment methods refreshed."
        }
        guard let payoutStatus else {
            return "Payout status refreshed."
        }
        let syncMessage: String
        if let syncedMethodCount, syncedMethodCount > 0 {
            syncMessage = " Updated \(syncedMethodCount) Stripe payout \(syncedMethodCount == 1 ? "method" : "methods")."
        } else {
            syncMessage = ""
        }
        return "Payout status updated. \(payoutOverviewState.message)\(syncMessage)"
    }

    /// Android parity (`AddCreditCardSheet` + `addPaymentMethodWithExternalAccount`): Stripe card token, then `addPaymentMethod` + `attachExternalAccount`.
    func addCard(name: String, number: String, expiry: String, cvc: String) async -> PaymentMethodActionResult {
        let sanitizedNumber = number.filter(\.isNumber)
        let sanitizedCVC = cvc.filter(\.isNumber)
        if name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return PaymentMethodActionResult(success: false, message: "Cardholder name is required.")
        }
        if let error = validateCardNumber(sanitizedNumber) {
            return PaymentMethodActionResult(success: false, message: error)
        }
        if let error = validateExpiry(expiry) {
            return PaymentMethodActionResult(success: false, message: error)
        }
        if let error = validateCVC(sanitizedCVC) {
            return PaymentMethodActionResult(success: false, message: error)
        }
        guard let expiryComponents = parsedExpiry(expiry) else {
            return PaymentMethodActionResult(success: false, message: "Expiry must be in MM/YY format.")
        }
        guard !currentUserId.isEmpty else {
            return PaymentMethodActionResult(success: false, message: "Please wait for the screen to finish loading, then try again.")
        }

        isWorking = true
        defer { isWorking = false }
        do {
            if StripePaymentsService.shared.bootstrap() == false,
               let error = StripePaymentsService.shared.lastConfigurationError {
                return PaymentMethodActionResult(success: false, message: AppErrorMapper.message(from: error))
            }
            let payoutTokenId = try await StripePaymentsService.shared.createCardToken(
                cardholderName: name,
                number: sanitizedNumber,
                expiryMonth: expiryComponents.month,
                expiryYear: expiryComponents.year,
                cvc: sanitizedCVC
            )
            let chargeTokenId = try await StripePaymentsService.shared.createCardToken(
                cardholderName: name,
                number: sanitizedNumber,
                expiryMonth: expiryComponents.month,
                expiryYear: expiryComponents.year,
                cvc: sanitizedCVC
            )
            let response = try await repository.createCardRecord(
                cardHolderName: name,
                brand: inferredCardBrand(for: sanitizedNumber),
                last4: String(sanitizedNumber.suffix(4)),
                expiryDate: expiry,
                isDefault: methods.isEmpty
            )
            do {
                let attachResponse = try await repository.attachExternalAccount(
                    paymentMethodId: response.paymentMethodId,
                    externalAccountToken: payoutTokenId,
                    methodType: "CARD",
                    chargeExternalAccountToken: chargeTokenId
                )
                applyImmediatePayoutLinkState(
                    paymentMethodId: response.paymentMethodId,
                    externalAccountId: attachResponse.externalAccountId
                )
                try await reloadLocalMethodAndPayoutState()
                if let linkedMethod = methods.first(where: { self.methodId($0) == response.paymentMethodId }) {
                    return PaymentMethodActionResult(success: true, message: successMessageForLinkedCard(linkedMethod))
                }
                return PaymentMethodActionResult(success: true, message: savedMessageForCard())
            } catch {
                try await reloadLocalMethodAndPayoutState()
                let pendingMessage = pendingLinkingMessageForCard(AppErrorMapper.message(from: error))
                return PaymentMethodActionResult(success: true, message: pendingMessage)
            }
        } catch {
            return PaymentMethodActionResult(success: false, message: AppErrorMapper.message(from: error))
        }
    }

    func relinkCard(methodId: String, name: String, number: String, expiry: String, cvc: String) async -> PaymentMethodActionResult {
        let cleanMethodId = methodId.trimmingCharacters(in: .whitespacesAndNewlines)
        let sanitizedNumber = number.filter(\.isNumber)
        let sanitizedCVC = cvc.filter(\.isNumber)
        guard !cleanMethodId.isEmpty else {
            return PaymentMethodActionResult(success: false, message: "Card identifier is missing.")
        }
        if name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return PaymentMethodActionResult(success: false, message: "Cardholder name is required.")
        }
        if let error = validateCardNumber(sanitizedNumber) {
            return PaymentMethodActionResult(success: false, message: error)
        }
        if let error = validateExpiry(expiry) {
            return PaymentMethodActionResult(success: false, message: error)
        }
        if let error = validateCVC(sanitizedCVC) {
            return PaymentMethodActionResult(success: false, message: error)
        }
        guard let expiryComponents = parsedExpiry(expiry) else {
            return PaymentMethodActionResult(success: false, message: "Expiry must be in MM/YY format.")
        }
        guard !currentUserId.isEmpty else {
            return PaymentMethodActionResult(success: false, message: "Please wait for the screen to finish loading, then try again.")
        }

        isWorking = true
        defer { isWorking = false }
        do {
            if StripePaymentsService.shared.bootstrap() == false,
               let error = StripePaymentsService.shared.lastConfigurationError {
                return PaymentMethodActionResult(success: false, message: AppErrorMapper.message(from: error))
            }
            let payoutTokenId = try await StripePaymentsService.shared.createCardToken(
                cardholderName: name,
                number: sanitizedNumber,
                expiryMonth: expiryComponents.month,
                expiryYear: expiryComponents.year,
                cvc: sanitizedCVC
            )
            let chargeTokenId = try await StripePaymentsService.shared.createCardToken(
                cardholderName: name,
                number: sanitizedNumber,
                expiryMonth: expiryComponents.month,
                expiryYear: expiryComponents.year,
                cvc: sanitizedCVC
            )
            let response = try await repository.attachExternalAccount(
                paymentMethodId: cleanMethodId,
                externalAccountToken: payoutTokenId,
                methodType: "CARD",
                chargeExternalAccountToken: chargeTokenId
            )
            applyImmediatePayoutLinkState(
                paymentMethodId: cleanMethodId,
                externalAccountId: response.externalAccountId
            )
            try await reloadLocalMethodAndPayoutState()
            if let linkedMethod = methods.first(where: { self.methodId($0) == cleanMethodId }),
               response.payoutAttachWarning == nil,
               response.externalAccountId?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false {
                return PaymentMethodActionResult(success: true, message: successMessageForLinkedCard(linkedMethod))
            }
            if response.walletTopUpReady {
                return PaymentMethodActionResult(
                    success: true,
                    message: walletTopUpSuccessMessage(payoutAttachWarning: response.payoutAttachWarning)
                )
            }
            if let linkedMethod = methods.first(where: { self.methodId($0) == cleanMethodId }) {
                return PaymentMethodActionResult(success: true, message: successMessageForLinkedCard(linkedMethod))
            }
            return PaymentMethodActionResult(success: true, message: "Card re-linked successfully.")
        } catch {
            return PaymentMethodActionResult(success: false, message: AppErrorMapper.message(from: error))
        }
    }

    func relinkBankAccount(
        methodId: String,
        bankName: String,
        accountHolderName: String,
        accountNumber: String,
        routingNumber: String,
        countryCode: String,
        currency: String
    ) async -> PaymentMethodActionResult {
        let cleanMethodId = methodId.trimmingCharacters(in: .whitespacesAndNewlines)
        let normalizedCountryCode = countryCode.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        let normalizedCurrency = currency.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        let sanitizedAccountNumber = normalizeBankAccountNumber(accountNumber, countryCode: normalizedCountryCode)
        let sanitizedRoutingNumber = routingNumber.filter(\.isNumber)

        guard !cleanMethodId.isEmpty else {
            return PaymentMethodActionResult(success: false, message: "Bank identifier is missing.")
        }
        if bankName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return PaymentMethodActionResult(success: false, message: "Bank name is required.")
        }
        if accountHolderName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return PaymentMethodActionResult(success: false, message: "Account holder name is required.")
        }
        if normalizedCountryCode.isEmpty {
            return PaymentMethodActionResult(success: false, message: "Country is required.")
        }
        if !isAfriexSupportedBankCountryCode(normalizedCountryCode) {
            return PaymentMethodActionResult(
                success: false,
                message: "Bank routes are limited to Afriex-supported Local and SWIFT countries. Pick a supported country."
            )
        }
        if normalizedCurrency.isEmpty {
            return PaymentMethodActionResult(success: false, message: "Currency is required.")
        }
        if let error = validateBankAccountNumber(sanitizedAccountNumber, countryCode: normalizedCountryCode) {
            return PaymentMethodActionResult(success: false, message: error)
        }
        if normalizedCountryCode == "US" && sanitizedRoutingNumber.count != 9 {
            return PaymentMethodActionResult(success: false, message: "Routing number is required for US accounts.")
        }
        guard !currentUserId.isEmpty else {
            return PaymentMethodActionResult(success: false, message: "Please wait for the screen to finish loading, then try again.")
        }

        isWorking = true
        defer { isWorking = false }

        do {
            if StripePaymentsService.shared.bootstrap() == false,
               let error = StripePaymentsService.shared.lastConfigurationError {
                return PaymentMethodActionResult(success: false, message: AppErrorMapper.message(from: error))
            }

            let payoutTokenId = try await StripePaymentsService.shared.createBankAccountToken(
                countryCode: normalizedCountryCode,
                currency: normalizedCurrency,
                accountNumber: sanitizedAccountNumber,
                routingNumber: normalizedCountryCode == "US" ? sanitizedRoutingNumber : nil,
                accountHolderName: accountHolderName
            )
            let chargeTokenId: String?
            if normalizedCountryCode == "US" {
                chargeTokenId = try await StripePaymentsService.shared.createBankAccountToken(
                    countryCode: normalizedCountryCode,
                    currency: normalizedCurrency,
                    accountNumber: sanitizedAccountNumber,
                    routingNumber: sanitizedRoutingNumber,
                    accountHolderName: accountHolderName
                )
            } else {
                chargeTokenId = nil
            }

            let attachResponse = try await repository.attachExternalAccount(
                paymentMethodId: cleanMethodId,
                externalAccountToken: payoutTokenId,
                methodType: "BANK",
                chargeExternalAccountToken: chargeTokenId,
                bankName: bankName,
                accountHolderName: accountHolderName,
                accountNumber: sanitizedAccountNumber,
                routingNumber: normalizedCountryCode == "US" ? sanitizedRoutingNumber : nil,
                country: normalizedCountryCode,
                currency: normalizedCurrency
            )
            applyImmediatePayoutLinkState(
                paymentMethodId: cleanMethodId,
                externalAccountId: attachResponse.externalAccountId
            )
            try await reloadLocalMethodAndPayoutState()
            if let linkedMethod = methods.first(where: { self.methodId($0) == cleanMethodId }),
               attachResponse.payoutAttachWarning == nil,
               attachResponse.externalAccountId?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false {
                return PaymentMethodActionResult(success: true, message: successMessageForLinkedBank(linkedMethod))
            }
            if attachResponse.walletTopUpReady {
                return PaymentMethodActionResult(
                    success: true,
                    message: bankTopUpSuccessMessage(
                        countryCode: normalizedCountryCode,
                        payoutAttachWarning: attachResponse.payoutAttachWarning
                    )
                )
            }
            if let linkedMethod = methods.first(where: { self.methodId($0) == cleanMethodId }) {
                return PaymentMethodActionResult(success: true, message: successMessageForLinkedBank(linkedMethod))
            }
            return PaymentMethodActionResult(success: true, message: "Bank linked successfully for payouts.")
        } catch {
            return PaymentMethodActionResult(success: false, message: AppErrorMapper.message(from: error))
        }
    }

    func addBankAccount(
        bankName: String,
        accountHolderName: String,
        accountNumber: String,
        routingNumber: String,
        countryCode: String,
        currency: String
    ) async -> PaymentMethodActionResult {
        let normalizedCountryCode = countryCode.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        let sanitized = normalizeBankAccountNumber(accountNumber, countryCode: normalizedCountryCode)
        let sanitizedRouting = routingNumber.filter(\.isNumber)
        let normalizedCurrency = currency.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        if bankName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return PaymentMethodActionResult(success: false, message: "Bank name is required.")
        }
        if accountHolderName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return PaymentMethodActionResult(success: false, message: "Account holder name is required.")
        }
        if normalizedCountryCode.isEmpty {
            return PaymentMethodActionResult(success: false, message: "Country is required.")
        }
        if !isAfriexSupportedBankCountryCode(normalizedCountryCode) {
            return PaymentMethodActionResult(
                success: false,
                message: "Bank routes are limited to Afriex-supported Local and SWIFT countries. Pick a supported country."
            )
        }
        if normalizedCurrency.isEmpty {
            return PaymentMethodActionResult(success: false, message: "Currency is required.")
        }
        if let error = validateBankAccountNumber(sanitized, countryCode: normalizedCountryCode) {
            return PaymentMethodActionResult(success: false, message: error)
        }
        if normalizedCountryCode == "US" && sanitizedRouting.count != 9 {
            return PaymentMethodActionResult(success: false, message: "Routing number is required for US accounts.")
        }
        guard !currentUserId.isEmpty else {
            return PaymentMethodActionResult(success: false, message: "Please wait for the screen to finish loading, then try again.")
        }

        isWorking = true
        defer { isWorking = false }
        do {
            let response = try await repository.createBankAccountRecord(
                bankName: bankName,
                accountHolderName: accountHolderName,
                accountNumber: sanitized,
                routingNumber: normalizedCountryCode == "US" ? sanitizedRouting : nil,
                countryCode: normalizedCountryCode,
                currency: normalizedCurrency,
                isDefault: methods.isEmpty
            )
            let afriexSync = await syncAfriexPayoutMethodsIfAvailable(paymentMethodId: response.paymentMethodId)
            let afriexMessage: String = {
                guard let afriexSync else {
                    return "Bank saved. Afriex route activation is still pending; use Refresh routes if it does not update shortly."
                }
                if afriexSync.syncedCount > 0 {
                    return "Bank saved. Afriex receive route verified and ready."
                }
                let detail = afriexSync.message.trimmingCharacters(in: .whitespacesAndNewlines)
                return detail.isEmpty ?
                    "Bank saved. Afriex route activation is pending." :
                    "Bank saved. Afriex route activation is pending: \(detail)"
            }()
            do {
                if StripePaymentsService.shared.bootstrap() == false,
                   let error = StripePaymentsService.shared.lastConfigurationError {
                    throw error
                }
                let payoutTokenId = try await StripePaymentsService.shared.createBankAccountToken(
                    countryCode: normalizedCountryCode,
                    currency: normalizedCurrency,
                    accountNumber: sanitized,
                    routingNumber: normalizedCountryCode == "US" ? sanitizedRouting : nil,
                    accountHolderName: accountHolderName
                )
                let chargeTokenId: String?
                if normalizedCountryCode == "US" {
                    chargeTokenId = try await StripePaymentsService.shared.createBankAccountToken(
                        countryCode: normalizedCountryCode,
                        currency: normalizedCurrency,
                        accountNumber: sanitized,
                        routingNumber: sanitizedRouting,
                        accountHolderName: accountHolderName
                    )
                } else {
                    chargeTokenId = nil
                }
                let attachResponse = try await repository.attachExternalAccount(
                    paymentMethodId: response.paymentMethodId,
                    externalAccountToken: payoutTokenId,
                    methodType: "BANK",
                    chargeExternalAccountToken: chargeTokenId
                )
                applyImmediatePayoutLinkState(
                    paymentMethodId: response.paymentMethodId,
                    externalAccountId: attachResponse.externalAccountId
                )
                try await reloadLocalMethodAndPayoutState()
                if let linkedMethod = methods.first(where: { self.methodId($0) == response.paymentMethodId }),
                   attachResponse.payoutAttachWarning == nil,
                   attachResponse.externalAccountId?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false {
                    return PaymentMethodActionResult(
                        success: true,
                        message: "\(afriexMessage) \(successMessageForLinkedBank(linkedMethod))"
                    )
                }
                if attachResponse.walletTopUpReady {
                    let topUpMessage = bankTopUpSuccessMessage(
                        countryCode: normalizedCountryCode,
                        payoutAttachWarning: attachResponse.payoutAttachWarning
                    )
                    if attachResponse.payoutAttachWarning?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false {
                        return PaymentMethodActionResult(success: true, message: "\(afriexMessage) \(topUpMessage)")
                    }
                }
                return PaymentMethodActionResult(
                    success: true,
                    message: "\(afriexMessage) \(savedMessageForBank(countryCode: normalizedCountryCode))"
                )
            } catch {
                try await reloadLocalMethodAndPayoutState()
                return PaymentMethodActionResult(
                    success: true,
                    message: "\(afriexMessage) Stripe bank linking is still pending: \(AppErrorMapper.message(from: error))"
                )
            }
        } catch {
            return PaymentMethodActionResult(success: false, message: AppErrorMapper.message(from: error))
        }
    }

    /// US bank via Stripe Financial Connections (Android `PaymentMethodsScreen` instant flow).
    func addUsBankAccountViaFinancialConnections(
        label: String,
        accountHolderName: String,
        email: String?,
        presenter: UIViewController
    ) async -> PaymentMethodActionResult {
        let cleanLabel = label.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanHolder = accountHolderName.trimmingCharacters(in: .whitespacesAndNewlines)
        if cleanLabel.isEmpty {
            return PaymentMethodActionResult(success: false, message: "Bank label is required.")
        }
        if cleanHolder.isEmpty {
            return PaymentMethodActionResult(success: false, message: "Account holder name is required.")
        }
        guard !currentUserId.isEmpty else {
            return PaymentMethodActionResult(success: false, message: "Please wait for the screen to finish loading, then try again.")
        }

        isWorking = true
        defer { isWorking = false }
        do {
            if StripePaymentsService.shared.bootstrap() == false,
               let error = StripePaymentsService.shared.lastConfigurationError {
                return PaymentMethodActionResult(success: false, message: AppErrorMapper.message(from: error))
            }
            let clientSecret = try await repository.createUsBankAccountSetupIntent(
                accountHolderName: cleanHolder,
                email: email
            )

            let returnURL = "volunteersapp://stripe-redirect"
            let collectedPaymentMethodId: String = try await withCheckedThrowingContinuation { continuation in
                let collector = STPBankAccountCollector()
                let params = STPCollectBankAccountParams.collectUSBankAccountParams(
                    with: cleanHolder,
                    email: email
                )
                collector.collectBankAccountForSetup(
                    clientSecret: clientSecret,
                    returnURL: returnURL,
                    params: params,
                    from: presenter,
                    onEvent: { _ in },
                    completion: { setupIntent, error in
                        if let error {
                            continuation.resume(throwing: error)
                            return
                        }
                        guard let setupIntent else {
                            continuation.resume(
                                throwing: PaymentMethodsError.invalidResponse("The bank setup session did not return a valid setup intent.")
                            )
                            return
                        }

                        if let paymentMethod = setupIntent.paymentMethod,
                           !paymentMethod.stripeId.isEmpty {
                            continuation.resume(returning: paymentMethod.stripeId)
                            return
                        }
                        let obj = setupIntent as AnyObject
                        let candidateKeys = ["paymentMethodID", "paymentMethodId", "paymentMethod", "payment_method"]
                        for key in candidateKeys {
                            if let value = obj.value?(forKey: key) as? String,
                               value.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix("pm_") {
                                continuation.resume(returning: value)
                                return
                            }
                        }

                        continuation.resume(
                            throwing: PaymentMethodsError.invalidResponse("The bank setup session did not return a linked payment method.")
                        )
                    }
                )
            }

            _ = try await repository.addUsBankAccountFromFinancialConnections(
                stripePaymentMethodId: collectedPaymentMethodId,
                label: cleanLabel,
                accountHolderName: cleanHolder,
                isDefault: methods.isEmpty
            )

            methods = try await repository.fetchPaymentMethods(uid: currentUserId)
            return PaymentMethodActionResult(
                success: true,
                message: savedMessageForBank(countryCode: "US")
            )
        } catch {
            return PaymentMethodActionResult(success: false, message: AppErrorMapper.message(from: error))
        }
    }

    /// National digits as sent to `requestMobileMoneyPhoneOtp` / `verifyMobileMoneyPhoneOtp` / `addMobileMoneyAccount`
    /// (matches Firebase `normalizeMobileMoneyPhoneE164` national trunk handling).
    func normalizedMobileMoneyNational(phone: String, dialCode: String) -> String {
        let raw = phone.filter(\.isNumber)
        let dialDigits = normalizeDialCode(dialCode).filter(\.isNumber)
        return Self.stripLeadingNationalTrunkZeros(raw, dialDigits: dialDigits)
    }

    /// Display key for OTP sent/verified state: `+CC` + national (same convention as server E.164 without `+` prefix in UI).
    func canonicalMobileMoneyOtpKey(phone: String, dialCode: String) -> String {
        "\(normalizeDialCode(dialCode))\(normalizedMobileMoneyNational(phone: phone, dialCode: dialCode))"
    }

    func addMobileMoneyAccount(
        phone: String,
        network: String,
        registeredName: String,
        country: String,
        dialCode: String,
        currency: String
    ) async -> PaymentMethodActionResult {
        let normalizedDialCode = normalizeDialCode(dialCode)
        if normalizedDialCode == "+" {
            return PaymentMethodActionResult(success: false, message: "Dial code is required.")
        }
        let national = normalizedMobileMoneyNational(phone: phone, dialCode: dialCode)
        if national.isEmpty {
            return PaymentMethodActionResult(success: false, message: "Phone number is required.")
        }
        if national.count < 8 || national.count > 15 {
            return PaymentMethodActionResult(success: false, message: "Phone number must be 8-15 digits.")
        }
        if network.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return PaymentMethodActionResult(success: false, message: "Network is required.")
        }
        if registeredName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return PaymentMethodActionResult(success: false, message: "Registered name is required.")
        }
        if country.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return PaymentMethodActionResult(success: false, message: "Country is required.")
        }
        let canonicalCountry = CountryDirectory.canonicalGlobalCountry(from: country)
            ?? MobileMoneyCountryProfile.profile(for: country)?.country
            ?? country.trimmingCharacters(in: .whitespacesAndNewlines)
        if !MobileMoneyCountryProfile.liveCorridorCountries.contains(canonicalCountry) {
            return PaymentMethodActionResult(
                success: false,
                message: "Mobile money is limited to Afriex live corridors. Pick a supported country."
            )
        }
        let normalizedCurrency = currency
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .uppercased()
        if normalizedCurrency.isEmpty {
            return PaymentMethodActionResult(success: false, message: "Currency is required.")
        }
        guard !currentUserId.isEmpty else {
            return PaymentMethodActionResult(success: false, message: "Please wait for the screen to finish loading, then try again.")
        }

        isWorking = true
        defer { isWorking = false }
        do {
            let response = try await repository.addMobileMoneyAccount(
                phone: national,
                network: network.trimmingCharacters(in: .whitespacesAndNewlines),
                registeredName: registeredName.trimmingCharacters(in: .whitespacesAndNewlines),
                country: country.trimmingCharacters(in: .whitespacesAndNewlines),
                dialCode: normalizedDialCode,
                currency: normalizedCurrency,
                isDefault: methods.isEmpty
            )
            let sync = await syncAfriexPayoutMethodsIfAvailable(paymentMethodId: response.paymentMethodId)
            if sync == nil {
                methods = try await repository.fetchPaymentMethods(uid: currentUserId)
                return PaymentMethodActionResult(
                    success: true,
                    message: "\(response.message) Phone ownership is confirmed. Tap Refresh routes if the receive route stays pending."
                )
            }
            if (sync?.syncedCount ?? 0) > 0 {
                let syncMessage = sync?.message.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                return PaymentMethodActionResult(
                    success: true,
                    message: syncMessage.isEmpty ?
                        "\(response.message) Mobile money receive route verified and ready." :
                        "\(response.message) \(syncMessage)"
                )
            }
            let detail = sync?.message.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if detail.localizedCaseInsensitiveContains("phone ownership") {
                // Ownership was already confirmed by OTP during save; surface the real next step.
                return PaymentMethodActionResult(
                    success: true,
                    message: "\(response.message) Provider route activation is still finishing. Tap Refresh routes in a moment."
                )
            }
            return PaymentMethodActionResult(
                success: true,
                message: detail.isEmpty ?
                    "\(response.message) Provider route activation is pending. Tap Refresh routes if it does not update shortly." :
                    "\(response.message) Provider route activation is pending: \(detail)"
            )
        } catch {
            return PaymentMethodActionResult(success: false, message: AppErrorMapper.message(from: error))
        }
    }

    func requestMobileMoneyVerification(methodId: String) async -> PaymentMethodActionResult {
        isWorking = true
        defer { isWorking = false }
        do {
            let message = try await repository.requestMobileMoneyVerification(paymentMethodId: methodId)
            methods = try await repository.fetchPaymentMethods(uid: currentUserId)
            return PaymentMethodActionResult(success: true, message: message)
        } catch {
            return PaymentMethodActionResult(success: false, message: AppErrorMapper.message(from: error))
        }
    }

    func requestMobileMoneyPhoneOtp(
        phone: String,
        dialCode: String
    ) async -> PaymentMethodActionResult {
        let normalizedDialCode = normalizeDialCode(dialCode)
        if normalizedDialCode == "+" {
            return PaymentMethodActionResult(success: false, message: "Dial code is required.")
        }
        let national = normalizedMobileMoneyNational(phone: phone, dialCode: dialCode)
        if national.isEmpty {
            return PaymentMethodActionResult(success: false, message: "Phone number is required.")
        }
        if national.count < 8 || national.count > 15 {
            return PaymentMethodActionResult(success: false, message: "Phone number must be 8-15 digits.")
        }
        do {
            let message = try await repository.requestMobileMoneyPhoneOtp(
                phone: national,
                dialCode: normalizedDialCode
            )
            return PaymentMethodActionResult(
                success: true,
                message: message.message,
                alreadyVerified: message.alreadyVerified
            )
        } catch {
            return PaymentMethodActionResult(success: false, message: AppErrorMapper.message(from: error))
        }
    }

    func verifyMobileMoneyPhoneOtp(
        phone: String,
        dialCode: String,
        code: String
    ) async -> PaymentMethodActionResult {
        let normalizedDialCode = normalizeDialCode(dialCode)
        if normalizedDialCode == "+" {
            return PaymentMethodActionResult(success: false, message: "Dial code is required.")
        }
        let national = normalizedMobileMoneyNational(phone: phone, dialCode: dialCode)
        if national.isEmpty {
            return PaymentMethodActionResult(success: false, message: "Phone number is required.")
        }
        if national.count < 8 || national.count > 15 {
            return PaymentMethodActionResult(success: false, message: "Phone number must be 8-15 digits.")
        }
        let cleanCode = code.filter(\.isNumber)
        if cleanCode.count != 6 {
            return PaymentMethodActionResult(success: false, message: "Enter the 6-digit code.")
        }
        do {
            let message = try await repository.verifyMobileMoneyPhoneOtp(
                phone: national,
                dialCode: normalizedDialCode,
                code: cleanCode
            )
            return PaymentMethodActionResult(
                success: true,
                message: message.message,
                alreadyVerified: message.alreadyVerified
            )
        } catch {
            return PaymentMethodActionResult(success: false, message: AppErrorMapper.message(from: error))
        }
    }

    func deletePaymentMethod(methodId: String) async -> PaymentMethodActionResult {
        guard !currentUserId.isEmpty else {
            return PaymentMethodActionResult(success: false, message: "You must be logged in.")
        }

        isWorking = true
        defer { isWorking = false }
        do {
            try await repository.deletePaymentMethod(uid: currentUserId, methodId: methodId)
            methods = try await repository.fetchPaymentMethods(uid: currentUserId)
            return PaymentMethodActionResult(success: true, message: "Payment method deleted successfully.")
        } catch {
            return PaymentMethodActionResult(success: false, message: AppErrorMapper.message(from: error))
        }
    }

    func setDefault(methodId: String) async -> PaymentMethodActionResult {
        guard !currentUserId.isEmpty else {
            return PaymentMethodActionResult(success: false, message: "You must be logged in.")
        }

        isWorking = true
        defer { isWorking = false }
        do {
            try await repository.setDefaultPaymentMethod(uid: currentUserId, methodId: methodId)
            methods = try await repository.fetchPaymentMethods(uid: currentUserId)
            return PaymentMethodActionResult(success: true, message: "Default payment method updated.")
        } catch {
            return PaymentMethodActionResult(success: false, message: AppErrorMapper.message(from: error))
        }
    }

    func isDefault(_ method: PaymentMethodRecord) -> Bool {
        method.isDefault == true
    }

    func methodId(_ method: PaymentMethodRecord) -> String {
        if let id = method.id?.trimmingCharacters(in: .whitespacesAndNewlines), !id.isEmpty {
            return id
        }
        if let external = method.externalAccountId?.trimmingCharacters(in: .whitespacesAndNewlines), !external.isEmpty {
            return external
        }
        return ""
    }

    func displayName(_ method: PaymentMethodRecord) -> String {
        switch normalizedType(method) {
        case "CARD":
            return method.label ?? method.brand ?? "Card"
        case "BANK":
            return method.label ?? method.bankName ?? "Bank Account"
        case "MOBILE_MONEY":
            let network = method.network ?? method.brand ?? "Mobile Money"
            let phone = method.phoneNumber ?? ""
            return phone.isEmpty ? network : "\(network) (\(phone))"
        default:
            return method.label ?? method.brand ?? method.type ?? "Method"
        }
    }

    func subtitle(_ method: PaymentMethodRecord) -> String {
        let last4 = method.last4 ?? "0000"
        switch normalizedType(method) {
        case "CARD":
            return "**** **** **** \(last4)"
        case "BANK":
            return "Account ****\(last4)"
        case "MOBILE_MONEY":
            let status = normalizedVerificationStatus(method)
                .replacingOccurrences(of: "_", with: " ")
                .capitalized
            let country = method.country?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return country.isEmpty ? status : "\(country) - \(status)"
        default:
            return "**** \(last4)"
        }
    }

    func setupStatusMessage(_ method: PaymentMethodRecord) -> String? {
        switch normalizedType(method) {
        case "CARD":
            let hasChargeMethod =
                method.chargePaymentMethodId?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
                || method.stripePaymentMethodId?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
            if !stripePayoutSetupAllowedForCurrentUser && !methodHasStripePayoutFootprint(method) {
                if hasChargeMethod {
                    return "Saved-card checkout and Send Money funding are ready. Cards can also be used for eligible Stripe withdrawals."
                }
                return "Saved card. Finish charge linking in Payment Methods to fund Send Money (including mobile money payouts)."
            }
            if method.requiresRelinkForCharges == true {
                return "Saved-card checkout for this card needs a separate re-link before it can fund Send Money."
            }
            if hasChargeMethod {
                if isMethodReadyForPayout(method) {
                    return "Charge-ready for Send Money funding. Stripe withdrawals are available for eligible commerce earnings."
                }
                return "Charge-ready for Send Money funding (including mobile money payouts). Stripe seller setup is only needed for Marketplace, Garage Sale, or paid Event earnings."
            }
            return "Saved-card checkout is not linked for this card yet. Link charges to fund Send Money."
        case "BANK":
            if method.providerDestinationSyncStatus?.trimmingCharacters(in: .whitespacesAndNewlines).uppercased() == "FAILED" {
                return method.lastProviderDestinationSyncError?.trimmedNonEmpty
                    ?? "This bank is saved, but provider route activation still needs attention."
            }
            if shouldSuppressStripePayoutState(for: method) || (!stripePayoutSetupAllowedForCurrentUser && !methodHasStripePayoutFootprint(method)) {
                if isSwiftBankMethod(method) {
                    return providerDestinationLooksReady(method) ?
                        "SWIFT bank ready for Afriex payout and withdraw only. It cannot fund Send Money." :
                        "SWIFT bank saved. Activate the Afriex payout route before receiving."
                }
                if providerDestinationLooksReady(method) {
                    return isUsAchFundingReady(method) ?
                        "Ready to receive Send Money and fund transfers by US ACH (USD)." :
                        "Ready to receive Send Money payouts."
                }
                return "Saved bank route. Activation appears when a supported receive route is available."
            }
            let hasAchSource =
                method.chargeSourceId?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
                || method.achDebitEnabled == true
            if hasAchSource {
                return isUsAchFundingReady(method) ?
                    "US bank verified for ACH funding (USD) and saved as a receive route. Stripe seller setup is separate." :
                    "US bank saved. Complete ACH verification to fund Send Money; it can still receive payouts."
            }
            if isSwiftBankMethod(method) {
                return "SWIFT bank saved as a payout-only receive route. It cannot fund Send Money—use a charge-ready card, a verified US bank (ACH), or mobile money."
            }
            return isUsBank(method) ?
                "US bank saved as a receive route. Verify it for ACH to fund Send Money. Stripe seller payout setup is optional and separate." :
                "This local bank is saved as a Send Money receive route. Bank funding is limited to verified US ACH banks."
        case "MOBILE_MONEY":
            if method.phoneOwnershipVerified != true {
                return "Phone ownership and route verification are required before this mobile-money route can be used."
            }
            if normalizedVerificationStatus(method) != "VERIFIED" {
                return "Verification is still required before this mobile-money route can be used."
            }
            if method.providerDestinationSyncStatus?.trimmingCharacters(in: .whitespacesAndNewlines).uppercased() == "FAILED" {
                return method.lastProviderDestinationSyncError?.trimmedNonEmpty
                    ?? "Phone is verified, but provider route activation still needs attention."
            }
            if !isVerifiedProviderMobileMoneyMethod(method) {
                return "Phone is verified. Provider route activation is still in progress."
            }
            let verificationMethod = method.verificationMethod?
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .uppercased()
            if verificationMethod == "OTP_AND_AFRIEX_NAME_MATCH" {
                return "Mobile-money name and route verified. Ready for supported receive routes."
            }
            if verificationMethod == "OTP_AND_AFRIEX_ROUTE_VALIDATED" {
                return "Mobile-money number and network verified. This corridor does not return the account holder name."
            }
            return "Mobile-money method verified and ready for supported receive routes."
        default:
            return nil
        }
    }

    func payoutDisplayState(for method: PaymentMethodRecord) -> StripePayoutDisplayState? {
        let type = normalizedType(method)
        guard type == "CARD" || type == "BANK" else { return nil }
        guard !shouldSuppressStripePayoutState(for: method) else { return nil }

        if isCountryUnsupportedForPayout(method) {
            return StripePayoutDisplayState(
                kind: .countryNotSupported,
                label: "Country Not Supported",
                message: countryUnsupportedPayoutMessage(for: method),
                actionTitle: nil
            )
        }

        let topUpReady = isChargeReadyForWalletTopUp(method)
        let payoutsEnabled = payoutStatus?.payoutsEnabled == true

        if topUpReady && isMethodReadyForPayout(method) {
            return StripePayoutDisplayState(
                kind: .readyToWithdraw,
                label: "Seller Payout Ready",
                message: readyToWithdrawMessage(for: method),
                actionTitle: nil
            )
        }

        if topUpReady {
            // Charge-ready cards fund Send Money; this state is also used for checkout / seller linking.
            let topUpMessage = topUpOnlyPayoutMessage(for: method, payoutsEnabled: payoutsEnabled)
            let label: String = {
                if type == "CARD" {
                    return WalletProductReleasePolicy.presentsAsPassThroughTransfers ? "Funding Ready" : "Checkout Ready"
                }
                return WalletProductReleasePolicy.presentsAsPassThroughTransfers ? "Route Saved" : "Top-up Ready"
            }()
            return StripePayoutDisplayState(
                kind: .topUpOnly,
                label: label,
                message: topUpMessage,
                actionTitle: payoutsEnabled ? (type == "CARD" ? "Link This Card" : "Link This Bank") : nil
            )
        }

        guard payoutsEnabled else {
            return StripePayoutDisplayState(
                kind: .incompleteAccount,
                label: "Continue Seller Setup",
                message: incompleteAccountPayoutMessage(for: method),
                actionTitle: nil
            )
        }

        let actionTitle = type == "CARD" ? "Link This Card" : "Link This Bank"
        return StripePayoutDisplayState(
            kind: .methodUnlinked,
            label: actionTitle,
            message: unlinkedPayoutMessage(for: method),
            actionTitle: actionTitle
        )
    }

    func normalizedVerificationStatus(_ method: PaymentMethodRecord) -> String {
        let status = (method.verificationStatus ?? "").trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        if !status.isEmpty {
            return status
        }
        return method.phoneOwnershipVerified == true ? "VERIFIED" : "UNVERIFIED"
    }

    func isReceiveRouteReady(_ method: PaymentMethodRecord) -> Bool {
        switch normalizedType(method) {
        case "BANK":
            return providerDestinationLooksReady(method)
        case "MOBILE_MONEY":
            return isVerifiedProviderMobileMoneyMethod(method)
        default:
            return false
        }
    }

    func receiveRouteDisplayState(for method: PaymentMethodRecord) -> ReceiveRouteDisplayState? {
        switch normalizedType(method) {
        case "BANK":
            if providerDestinationLooksReady(method) {
                return ReceiveRouteDisplayState(
                    kind: .ready,
                    label: "Receive Ready",
                    message: "This bank can receive supported direct transfers."
                )
            }
            return ReceiveRouteDisplayState(
                kind: .saved,
                label: "Saved Route",
                message: method.lastProviderDestinationSyncError?.trimmedNonEmpty
                    ?? "This bank is saved. Receive activation appears when a supported provider route is available."
            )
        case "MOBILE_MONEY":
            if isVerifiedProviderMobileMoneyMethod(method) {
                return ReceiveRouteDisplayState(
                    kind: .ready,
                    label: "Receive Ready",
                    message: "This mobile money route can receive supported direct transfers."
                )
            }
            if method.phoneOwnershipVerified != true || normalizedVerificationStatus(method) != "VERIFIED" {
                return ReceiveRouteDisplayState(
                    kind: .verify,
                    label: "Verify Route",
                    message: "Phone ownership and route verification are still needed before this mobile money route can receive transfers."
                )
            }
            return ReceiveRouteDisplayState(
                kind: .saved,
                label: "Saved Route",
                message: method.lastProviderDestinationSyncError?.trimmedNonEmpty
                    ?? "This mobile money route is saved and waiting for provider activation."
            )
        default:
            return nil
        }
    }

    private func normalizedType(_ method: PaymentMethodRecord) -> String {
        (method.type ?? "").trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
    }

    private var shouldPreferRegionalPayoutSetupOnly: Bool {
        if hasStripePayoutFootprint {
            return false
        }
        return hasProviderHostedSettlementDestinations
    }

    private var stripePayoutSetupAllowedForCurrentUser: Bool {
        if hasStripePayoutFootprint {
            return true
        }
        if let profileCountry = profileCountry?.trimmedNonEmpty {
            return CountryDirectory.isStripeSupportedPayoutCountry(profileCountry)
        }
        return methods.contains { method in
            let type = normalizedType(method)
            guard type == "CARD" || type == "BANK" else { return false }
            return CountryDirectory.isStripeSupportedPayoutCountry(method.country)
        }
    }

    private var hasStripePayoutFootprint: Bool {
        if let payoutStatus, payoutStatus.hasAccount || payoutStatus.detailsSubmitted || payoutStatus.payoutsEnabled {
            return true
        }
        return methods.contains(where: methodHasStripePayoutFootprint)
    }

    private var hasProviderHostedSettlementDestinations: Bool {
        mobileMoneyMethods.contains { isVerifiedProviderMobileMoneyMethod($0) }
            || bankMethods.contains { providerDestinationLooksReady($0) }
    }

    private func methodHasStripePayoutFootprint(_ method: PaymentMethodRecord) -> Bool {
        let type = normalizedType(method)
        guard type == "CARD" || type == "BANK" else { return false }
        return method.externalAccountId?.trimmedNonEmpty != nil
            || method.requiresPayoutSetup == true
            || method.payoutReady == true
    }

    private func shouldSuppressStripePayoutState(for method: PaymentMethodRecord) -> Bool {
        shouldPreferRegionalPayoutSetupOnly && !methodHasStripePayoutFootprint(method)
    }

    private func providerDestinationLooksReady(_ method: PaymentMethodRecord) -> Bool {
        guard normalizedType(method) == "BANK" else { return false }
        let hasCountry = method.country?.trimmedNonEmpty != nil
        let hasHolderName =
            method.accountHolderName?.trimmedNonEmpty != nil ||
            method.registeredName?.trimmedNonEmpty != nil ||
            method.holderName?.trimmedNonEmpty != nil
        let hasProviderDestination =
            method.providerDestinationPaymentMethodId?.trimmedNonEmpty != nil ||
            method.afriexDestinationPaymentMethodId?.trimmedNonEmpty != nil ||
            method.destinationId?.trimmedNonEmpty != nil
        return hasCountry && hasHolderName && hasProviderDestination && method.providerDestinationVerified != false
    }

    private func isVerifiedProviderMobileMoneyMethod(_ method: PaymentMethodRecord) -> Bool {
        normalizedType(method) == "MOBILE_MONEY"
            && method.phoneOwnershipVerified == true
            && normalizedVerificationStatus(method) == "VERIFIED"
            && method.providerDestinationVerified != false
            && (method.providerDestinationPaymentMethodId?.trimmedNonEmpty != nil
                || method.afriexDestinationPaymentMethodId?.trimmedNonEmpty != nil
                || method.destinationId?.trimmedNonEmpty != nil)
    }

    private func sanitizedPayoutLinkingNote(_ raw: String) -> String {
        AppErrorMapper.sanitizeUserFacingMessage(raw)
    }

    private func walletTopUpSuccessMessage(payoutAttachWarning: String?) -> String {
        let note = payoutAttachWarning?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if note.isEmpty {
            return "Card saved for Stripe checkout, Send Money funding, and eligible Stripe withdrawals."
        }
        return "Card saved for Stripe checkout, Send Money funding, and eligible Stripe withdrawals. Seller payout setup is separate: \(sanitizedPayoutLinkingNote(note))"
    }

    private func bankTopUpSuccessMessage(countryCode: String, payoutAttachWarning: String?) -> String {
        let note = payoutAttachWarning?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if note.isEmpty {
            return savedMessageForBank(countryCode: countryCode)
        }
        return "Bank saved for Afriex receive routes (US ACH banks can also fund Send Money; SWIFT is payout-only). Seller payout setup is separate: \(sanitizedPayoutLinkingNote(note))"
    }

    private func successMessageForLinkedCard(_ method: PaymentMethodRecord) -> String {
        if isChargeReadyForWalletTopUp(method) && isMethodReadyForPayout(method) {
            return "Card saved for Stripe checkout and withdrawals. Seller payout setup is also active for eligible commerce earnings."
        }
        if isMethodReadyForPayout(method) {
            return "Card is linked to the seller payout setup for eligible commerce earnings."
        }
        if isChargeReadyForWalletTopUp(method) {
            return "Card is charge-ready for Send Money funding (including mobile money payouts)."
        }
        return "Card saved. Refresh to see its status."
    }

    private func successMessageForLinkedBank(_ method: PaymentMethodRecord) -> String {
        if providerDestinationLooksReady(method) {
            if isSwiftBankMethod(method) {
                return "SWIFT bank ready as a payout-only receive route. It cannot fund Send Money."
            }
            return isUsAchFundingReady(method) ?
                "US bank ready to receive Send Money and fund transfers by ACH (USD)." :
                "Local bank saved as a Send Money receive route."
        }
        if isMethodReadyForPayout(method) {
            return "Bank is linked to the seller payout setup for eligible commerce earnings."
        }
        return "Bank saved. Refresh to see its Afriex route status."
    }

    private func savedMessageForCard() -> String {
        "Card saved for Stripe checkout, Send Money funding, and eligible Stripe withdrawals. Seller setup is only needed for Marketplace, Garage Sale, or paid Event earnings."
    }

    private func pendingLinkingMessageForCard(_ detail: String) -> String {
        let note = sanitizedPayoutLinkingNote(detail)
        return "Card saved. Saved-card checkout is ready, but the method refresh needs attention: \(note)"
    }

    private func savedMessageForBank(countryCode: String) -> String {
        if countryCode == "US" {
            return "US bank saved. It can receive Send Money, and funds transfers by ACH (USD) once ACH verification completes. Stripe seller setup is separate."
        }
        if isSwiftOnlyPayoutCountryCode(countryCode) {
            return "SWIFT bank saved as a payout-only receive route. It cannot fund Send Money—use a charge-ready card, a verified US bank (ACH), or mobile money."
        }
        return "Local bank saved. It becomes a Send Money receive route after the transfer route is verified. Bank funding is available for verified US ACH banks only."
    }

    private func pendingLinkingMessageForBank(countryCode: String, detail: String) -> String {
        let note = sanitizedPayoutLinkingNote(detail)
        if countryCode == "US" {
            return "US bank saved. Afriex route refresh needs attention: \(note)"
        }
        return "Bank account saved. Its Afriex receive-route refresh needs attention: \(note)."
    }

    private func isUsBank(_ method: PaymentMethodRecord) -> Bool {
        normalizedCountryCode(for: method) == "US"
    }

    func isUsAchFundingReady(_ method: PaymentMethodRecord) -> Bool {
        guard isUsBank(method), !isSwiftBankMethod(method) else { return false }
        let status = (method.chargeSourceStatus ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return method.chargeSourceId?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false && status == "verified"
    }

    var localBankMethods: [PaymentMethodRecord] {
        bankMethods.filter { !isSwiftBankMethod($0) }
    }

    var swiftBankMethods: [PaymentMethodRecord] {
        bankMethods.filter { isSwiftBankMethod($0) }
    }

    private func isSwiftBankMethod(_ method: PaymentMethodRecord) -> Bool {
        let channel = (method.providerChannel ?? method.afriexProviderChannel ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .uppercased()
        if channel == "SWIFT" || channel == "WIRE" {
            return true
        }
        let code = normalizedCountryCode(for: method)
        guard !code.isEmpty else { return false }
        return isSwiftOnlyPayoutCountryCode(code)
    }

    private func isSwiftOnlyPayoutCountryCode(_ countryCode: String) -> Bool {
        let code = countryCode.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard !code.isEmpty else { return false }
        return MobileMoneyCountryProfile.swiftOnlyPayoutCountries.contains {
            CountryDirectory.regionCode(forCountryName: $0)?.uppercased() == code
        }
    }

    private func isMethodReadyForPayout(_ method: PaymentMethodRecord) -> Bool {
        if method.payoutReady == true {
            return true
        }
        let hasExternalAccount = method.externalAccountId?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
        return hasExternalAccount && method.requiresPayoutSetup != true
    }

    /// Stripe charge source is linked for Afriex provider-hosted wallet top-ups (separate from Connect payout linking).
    private func isChargeReadyForWalletTopUp(_ method: PaymentMethodRecord) -> Bool {
        switch normalizedType(method) {
        case "CARD":
            let hasChargeMethod =
                method.chargePaymentMethodId?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
                || method.stripePaymentMethodId?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
            return hasChargeMethod && method.requiresRelinkForCharges != true
        case "BANK":
            let hasChargeSource = method.chargeSourceId?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
            return hasChargeSource && method.requiresRelinkForCharges != true
        default:
            return false
        }
    }

    private func isCountryUnsupportedForPayout(_ method: PaymentMethodRecord) -> Bool {
        let type = normalizedType(method)
        guard type == "CARD" || type == "BANK" else { return false }
        guard let country = method.country?.trimmingCharacters(in: .whitespacesAndNewlines), !country.isEmpty else {
            return false
        }
        return CountryDirectory.isStripeSupportedPayoutCountry(country) == false
    }

    private func incompleteAccountPayoutMessage(for _: PaymentMethodRecord) -> String {
        if let payoutStatus, !payoutStatus.currentlyDue.isEmpty {
            return "Finish seller payout setup before adding a payout destination for commerce earnings. Still required: \(formattedRequirementList(from: payoutStatus.currentlyDue))."
        }
        return "Finish seller payout setup before adding a payout destination for commerce earnings."
    }

    private func unlinkedPayoutMessage(for method: PaymentMethodRecord) -> String {
        if normalizedType(method) == "CARD" {
            return "Your seller account is ready, but this saved card is not linked to its payout destination. Re-enter the card details only if seller setup asks you to confirm it."
        }
        return "Your seller account is ready, but this saved bank is not linked to its payout destination. Re-enter the full bank details only if seller setup asks you to confirm it."
    }

    private func readyToWithdrawMessage(for method: PaymentMethodRecord) -> String {
        if normalizedType(method) == "CARD" {
            return "This card is linked and ready for eligible seller commerce earnings."
        }
        return "This bank is linked and ready for eligible seller commerce earnings."
    }

    private func countryUnsupportedPayoutMessage(for method: PaymentMethodRecord) -> String {
        let methodLabel = normalizedType(method) == "CARD" ? "card" : "bank"
        let rawCountry = method.country?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let country = CountryDirectory.canonicalGlobalCountry(from: rawCountry)
            ?? CountryDirectory.localizedCountryName(forRegionCode: rawCountry)
            ?? rawCountry
        if country.isEmpty {
            return "This \(methodLabel) cannot be used as a seller payout destination in the current market."
        }
        return "This \(methodLabel) is saved in \(country), which is not supported for seller payouts in the current market."
    }

    private func topUpOnlyOverviewMessage(count: Int) -> String {
        if let payoutStatus, payoutStatus.hasAccount || payoutStatus.detailsSubmitted {
            return "\(count) saved \(count == 1 ? "method is" : "methods are") ready for checkout or Afriex routes, but seller setup still needs a payout destination before commerce earnings can go live."
        }
        return "\(count) saved \(count == 1 ? "method is" : "methods are") ready for Stripe checkout or Afriex bank/mobile-money routes. Finish seller setup only if you want to receive Stripe commerce earnings."
    }

    private func topUpOnlyPayoutMessage(for method: PaymentMethodRecord, payoutsEnabled: Bool) -> String {
        let methodLabel = normalizedType(method) == "CARD" ? "card" : "bank"
        let attachNote = method.lastPayoutAttachError?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if normalizedType(method) == "CARD" {
            if let attachNote, !attachNote.isEmpty {
                return "This card is ready for Stripe checkout. Seller payout linking still needs attention: \(sanitizedPayoutLinkingNote(attachNote))"
            }
            if payoutsEnabled {
                return "This card is ready for Stripe checkout and Send Money funding. Link it separately only if you need seller withdrawals for commerce earnings."
            }
            return "This card is charge-ready for Send Money funding (including mobile money payouts). Seller setup is only for commerce earnings."
        }
        if let attachNote, !attachNote.isEmpty {
            return "This \(methodLabel) is saved. Seller payout linking still needs attention: \(sanitizedPayoutLinkingNote(attachNote))"
        }
        if payoutsEnabled {
            return "This \(methodLabel) is saved for Afriex routes. Add a seller payout destination separately before receiving commerce earnings."
        }
        if isSwiftBankMethod(method) {
            return "This SWIFT bank is saved for Afriex payout and withdraw only. Seller setup is only needed for commerce earnings."
        }
        return "This \(methodLabel) is saved for Afriex local funding and payout. Seller setup is only needed for commerce earnings."
    }

    private func isAfriexSupportedBankCountryCode(_ countryCode: String) -> Bool {
        let code = countryCode.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard !code.isEmpty else { return false }
        return MobileMoneyCountryProfile.bankRecipientCountries.contains { country in
            CountryDirectory.regionCode(forCountryName: country)?.uppercased() == code
        }
    }

    private func formattedRequirementList(from rawItems: [String]) -> String {
        rawItems
            .prefix(4)
            .map { item in
                item
                    .replacingOccurrences(of: ".", with: " ")
                    .replacingOccurrences(of: "_", with: " ")
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                    .localizedCapitalized
            }
            .joined(separator: ", ")
    }

    private func normalizedCountryCode(for method: PaymentMethodRecord) -> String {
        let raw = method.country?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if raw.isEmpty {
            return ""
        }
        let uppercased = raw.uppercased()
        if uppercased.count == 2 {
            return uppercased
        }
        return CountryDirectory.regionCode(forCountryName: raw) ?? uppercased
    }

    private func validateCardNumber(_ number: String) -> String? {
        if number.isEmpty { return "Card number is required." }
        if number.count < 12 || number.count > 19 { return "Card number length is invalid." }
        if !passesLuhn(number) { return "Card number is invalid." }
        return nil
    }

    private func validateExpiry(_ expiry: String) -> String? {
        let pattern = try? NSRegularExpression(pattern: "^(0[1-9]|1[0-2])/[0-9]{2}$")
        let range = NSRange(location: 0, length: expiry.count)
        guard pattern?.firstMatch(in: expiry, options: [], range: range) != nil else {
            return "Expiry must be in MM/YY format."
        }

        let parts = expiry.split(separator: "/")
        guard parts.count == 2,
              let month = Int(parts[0]),
              let year = Int(parts[1]) else {
            return "Expiry must be in MM/YY format."
        }

        let calendar = Calendar.current
        let currentYear = calendar.component(.year, from: Date()) % 100
        let currentMonth = calendar.component(.month, from: Date())

        if year < currentYear || (year == currentYear && month < currentMonth) {
            return "Card is expired."
        }

        return nil
    }

    private func validateCVC(_ cvc: String) -> String? {
        if cvc.isEmpty { return "Security code is required." }
        if cvc.count < 3 || cvc.count > 4 { return "Security code must be 3 or 4 digits." }
        return nil
    }

    private func parsedExpiry(_ expiry: String) -> (month: UInt, year: UInt)? {
        let parts = expiry.split(separator: "/")
        guard parts.count == 2,
              let monthValue = UInt(parts[0]),
              let yearValue = UInt(parts[1]) else {
            return nil
        }

        let normalizedYear: UInt
        if yearValue < 100 {
            normalizedYear = 2000 + yearValue
        } else {
            normalizedYear = yearValue
        }

        return (monthValue, normalizedYear)
    }

    private func inferredCardBrand(for cardNumber: String) -> String {
        if cardNumber.hasPrefix("4") { return "VISA" }
        let prefix2 = Int(cardNumber.prefix(2)) ?? 0
        let prefix4 = Int(cardNumber.prefix(4)) ?? 0
        if (51...55).contains(prefix2) || (2221...2720).contains(prefix4) {
            return "MASTERCARD"
        }
        if ["34", "37"].contains(String(cardNumber.prefix(2))) {
            return "AMEX"
        }
        if ["60", "65", "64"].contains(String(cardNumber.prefix(2))) || cardNumber.hasPrefix("6011") {
            return "DISCOVER"
        }
        return "CARD"
    }

    private func normalizeBankAccountNumber(_ input: String, countryCode: String) -> String {
        let compact = input.replacingOccurrences(of: " ", with: "")
        if countryCode == "US" {
            return String(compact.filter(\.isNumber).prefix(18))
        }
        return String(compact.filter { $0.isLetter || $0.isNumber }.uppercased().prefix(34))
    }

    private func validateBankAccountNumber(_ number: String, countryCode: String) -> String? {
        if number.isEmpty { return "Account number is required." }
        if countryCode == "US" {
            if number.contains(where: { !$0.isNumber }) { return "Account number must contain digits only." }
            if number.count < 6 { return "Account number is too short." }
            if number.count > 18 { return "Account number is too long." }
            return nil
        }

        if number.count < 6 { return "Account number/IBAN is too short." }
        if number.count > 34 { return "Account number/IBAN is too long." }
        return nil
    }

    private func passesLuhn(_ number: String) -> Bool {
        var sum = 0
        var shouldDouble = false

        for char in number.reversed() {
            guard var digit = Int(String(char)) else { return false }
            if shouldDouble {
                digit *= 2
                if digit > 9 { digit -= 9 }
            }
            sum += digit
            shouldDouble.toggle()
        }
        return sum % 10 == 0
    }

    private func normalizeDialCode(_ value: String) -> String {
        let digits = value.filter(\.isNumber)
        return digits.isEmpty ? "+" : "+\(digits)"
    }

    private static let significantLeadingZeroDialDigits: Set<String> = ["225"]

    /// Strip national trunk zeros before merging with country calling code (parity with Firebase `normalizeMobileMoneyPhoneE164`).
    private static func stripLeadingNationalTrunkZeros(_ nationalDigits: String, dialDigits: String) -> String {
        var digits = nationalDigits
        if significantLeadingZeroDialDigits.contains(dialDigits) {
            if digits.hasPrefix(dialDigits) {
                let nationalDigits = String(digits.dropFirst(dialDigits.count))
                if nationalDigits.count == 9, !nationalDigits.hasPrefix("0") {
                    digits = "0\(nationalDigits)"
                }
            } else if digits.count == 9, !digits.hasPrefix("0") {
                digits = "0\(digits)"
            }
            return digits
        }
        guard !dialDigits.isEmpty, digits.first == "0", !digits.hasPrefix(dialDigits) else {
            return digits
        }
        let stripped = String(digits.drop(while: { $0 == "0" }))
        if stripped.count >= 8 && stripped.count <= 15 {
            digits = stripped
        }
        return digits
    }
}

private extension String {
    var trimmedNonEmpty: String? {
        let cleaned = trimmingCharacters(in: .whitespacesAndNewlines)
        return cleaned.isEmpty ? nil : cleaned
    }
}
