import Foundation

enum WalletProductReleasePolicy {
    /// Pass-through remittance only: collect from funding, pay out to recipient. Never custody customer funds.
    static let holdsCustomerFunds = false
    static let isTransactionOnlyRelease = true

    /// Single gate for Add Money / Withdraw / wallet-balance funding. Always false while custody is off.
    static var allowsStoredBalance: Bool {
        holdsCustomerFunds && !isTransactionOnlyRelease
    }

    /// UI and copy for collect-and-payout (no in-app balance).
    static var presentsAsPassThroughTransfers: Bool {
        !holdsCustomerFunds || isTransactionOnlyRelease
    }

    static let directTransferHeadline = "Direct transfers"
    static let directTransferSummary = "Use a saved Stripe card, verified US bank (ACH), or mobile-money funding method to send to members, banks, and verified mobile-money routes. This app does not hold customer funds."
    static let noHeldFundsTitle = "No stored balance"
    static let noHeldFundsMessage = "This app does not hold customer funds."
    static let noHeldFundsDetail = "Money is collected from your funding method and paid out to the recipient. Fund with a Stripe card, a verified US bank (ACH, debits USD), or mobile money; SWIFT banks are payout-only."
    /// Kept for call sites that previously said “balance coming soon.”
    static let storedBalanceUnavailableTitle = noHeldFundsTitle
    static let storedBalanceUnavailableMessage = noHeldFundsMessage
    static let storedBalanceUnavailableDetail = noHeldFundsDetail
    static let walletFundingUnavailableMessage = "This app does not hold funds. Fund Send Money with a saved card, a verified US bank (ACH), or mobile money (not SWIFT)."
    static let agentServicesUnavailableMessage = "Direct send is live while cash pickup and agent cash routes stay off."
    static let transactionFundingHint = "Choose a saved card, verified US bank (ACH), or mobile money funding method. Stripe cards are preferred for mobile money payouts. Mobile money cannot fund bank or SWIFT delivery. SWIFT is payout only. Funds are collected and paid out—nothing is stored in the app."
    static let transferRoutesSummary = "Cards fund Send Money. Mobile money funds and receives where corridors allow. Local banks receive payouts (US banks can also fund by ACH). SWIFT banks are payout-only. The app does not hold balances."
    static let transferHubTitle = "Transfers"
    static let transferHubActionTitle = "Transfers, Send Money"
    static let transferHubSummary = "Keep direct send, payment methods, recipients, and activity in one place."
    static let transferHubOpenTitle = "Open Transfer Center"
    static let transferSetupTitle = "Transfer setup"
    static let transferSetupLoadedMessage = "Transfer setup loaded."
    static let transferSetupRequiredMessage = "Complete your transfer setup from Transfers before sending money."
    static let futureMoneyToolsSetupMessage = "Complete your transfer setup from Transfers before using future money tools."
    static let secureAccessTitle = "Transfer Security"
    static let secureAccessUnlockReason = "Unlock Transfers"
    static let secureAccessUnlockedMessage = "Transfers unlocked."
}
