package com.example.volunteersApp.wallet

/**
 * Server-backed receive status for an App User browse/search row.
 * A ready dot is shown only when the member is registered and at least one
 * verified App User receive route is actually ready.
 */
data class AppUserReceiveReadiness(
    val registered: Boolean = false,
    val readyToReceive: Boolean = false,
    val hasReadyMobileMoney: Boolean = false,
    val hasReadyBank: Boolean = false,
) {
    val showGreenDot: Boolean
        get() = registered && readyToReceive && (hasReadyMobileMoney || !hasReadyBank)

    val showBlueDot: Boolean
        get() = registered && readyToReceive && hasReadyBank
}

fun appUserReceiveReadinessFromMethods(
    registered: Boolean,
    hasPayoutAccount: Boolean?,
    methods: List<PaymentMethod>,
    isReady: (PaymentMethod) -> Boolean,
): AppUserReceiveReadiness {
    if (!registered) {
        return AppUserReceiveReadiness()
    }
    val readyMethods = methods.filter(isReady)
    val hasReadyMobileMoney = readyMethods.any { it is PaymentMethod.MobileMoney }
    val hasReadyBank = readyMethods.any { it is PaymentMethod.BankAccount }
    val readyToReceive = hasPayoutAccount == true || readyMethods.isNotEmpty()
    return AppUserReceiveReadiness(
        registered = true,
        readyToReceive = readyToReceive,
        hasReadyMobileMoney = hasReadyMobileMoney,
        hasReadyBank = hasReadyBank,
    )
}
