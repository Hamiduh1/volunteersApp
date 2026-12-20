package com.example.volunteersApp.wallet

/**
 * Mirrors iOS `WalletProductReleasePolicy`.
 *
 * Transaction-only release ships Send Money with external funding only:
 * - Stripe: card/debit and verified bank/ACH funding
 * - Provider rails: supported mobile-money collection and mobile-money/bank payout
 *
 * No custodial wallet balance spend, add/withdraw, or agent cash in this release.
 * Flip [isTransactionOnlyRelease] to false when the full hosted wallet ships.
 *
 * Apps must never call provider REST; Cloud Functions own partner APIs.
 */
object WalletProductReleasePolicy {
    const val isTransactionOnlyRelease: Boolean = true

    /** True when the app does not hold customer balances (iOS holdsCustomerFunds = false). */
    val holdsCustomerFunds: Boolean
        get() = !isTransactionOnlyRelease

    val hubTitle: String
        get() = if (isTransactionOnlyRelease) "Transfers" else "Global Wallet"

    val hubSubtitle: String
        get() = if (isTransactionOnlyRelease) {
            "Send money with linked card, verified bank, or mobile money. Funds go straight to your recipient — nothing is stored in an app balance."
        } else {
            "Transfers, balance, and payout history in one place."
        }

    val directTransferSummary: String =
        "Use a saved card, verified US bank (ACH), or mobile-money funding method to send to members, banks, and verified mobile-money routes. This app does not hold customer funds."

    const val noHeldFundsTitle: String = "No stored balance"
    const val noHeldFundsMessage: String = "This app does not hold customer funds."
    const val noHeldFundsDetail: String =
        "Money is collected from your funding method and paid out to the recipient. Fund with a card, a verified US bank (ACH, debits USD), or mobile money; SWIFT banks are payout-only."
    const val walletFundingUnavailableMessage: String =
        "This app does not hold funds. Fund Send Money with a saved card, a verified US bank (ACH), or mobile money (not SWIFT)."
    const val bankDeliveryFundingHint: String =
        "Fund this bank or SWIFT delivery with a charge-ready card or a verified US bank (ACH). Mobile money, SWIFT banks, and unverified local banks cannot fund this route."
    const val agentServicesUnavailableMessage: String =
        "Direct send is live while cash pickup and agent cash routes stay off."
    const val transferToolsSubtitle: String =
        "Send to members, bank accounts, or mobile money, manage recipients, and track delivery."

    val comingSoonMessage: String
        get() = "Coming soon — stored balance, add money, withdraw, and agent cash unlock with the full wallet release."

    /** Stripe / external funding types allowed while balance custody is off. */
    val transactionOnlyFundingTypes: Set<String> = setOf(
        "EXTERNAL_CARD",
        "EXTERNAL_BANK",
        "EXTERNAL_MOBILE_MONEY",
    )

    /** Custodial / balance funding aliases that must never fund Send Money. */
    val blockedCustodialFundingTypes: Set<String> = setOf(
        "WALLET",
        "PROVIDER_HOSTED_WALLET",
        "HOSTED_WALLET",
        "BALANCE",
        "STORED_BALANCE",
        "MOBILE_MONEY", // bare MM is not an EXTERNAL_* funding type
    )
}
