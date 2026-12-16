package com.example.volunteersApp.wallet

import java.util.Locale

/** Server marker: payout route still waiting on provider resolve. */
const val MM_PENDING_ROUTE_VALIDATION = "PENDING_AFRIEX_PAYOUT_VALIDATION"

/** Server marker: sender confirmed the recipient while provider resolve was down. */
const val MM_RESOLVE_UNAVAILABLE_CUSTOMER_CONFIRMED = "AFRIEX_RESOLVE_UNAVAILABLE_CUSTOMER_CONFIRMED"

/** Server marker: beneficiary saved while provider resolve was unavailable. */
const val MM_PENDING_ROUTE_RESOLUTION_STATUS = "PENDING_AFRIEX_ROUTE_RESOLUTION"

/** Payment-method marker after OTP when destination resolve is still pending. */
const val MM_PENDING_PROVIDER_VERIFICATION_STATUS = "PENDING_PROVIDER_VERIFICATION"

const val PENDING_MOBILE_MONEY_RECIPIENT_MESSAGE =
    "This mobile money recipient is saved as pending until the provider can confirm the number. Quote and Send stay locked — tap Check again to re-check."

/** Registration approval alone can mean that the provider route is pending. */
fun isMobileMoneyRegistrationRouteVerified(canProceed: Boolean, routeVerified: Boolean?): Boolean =
    canProceed && routeVerified == true

private fun normalizeToken(raw: String?): String =
    raw.orEmpty().trim().uppercase(Locale.US).replace(Regex("[\\s-]+"), "_")

private fun isMobileMoneyTypeToken(raw: String?): Boolean {
    val type = normalizeToken(raw)
    return type == "MOBILE_MONEY" || type == "MOBILEMONEY"
}

private fun hasPendingVerificationStatus(status: String?): Boolean {
    val normalized = normalizeToken(status)
    return normalized == MM_PENDING_ROUTE_RESOLUTION_STATUS ||
        normalized == MM_PENDING_PROVIDER_VERIFICATION_STATUS
}

private fun hasPendingRouteValidation(validation: String?): Boolean =
    normalizeToken(validation) == MM_PENDING_ROUTE_VALIDATION

/**
 * True when a mobile-money beneficiary must not be quoted or paid yet.
 * Soft catalog confirmation alone never clears this while the route is unresolved.
 */
fun hasPendingMobileMoneyRoute(
    type: String?,
    isVerified: Boolean,
    accountRouteVerified: Boolean,
    providerRouteValidation: String? = null,
    verificationStatus: String? = null,
): Boolean {
    if (!isMobileMoneyTypeToken(type ?: "MOBILE_MONEY")) return false
    if (!isVerified) return true
    if (!accountRouteVerified) return true
    if (hasPendingRouteValidation(providerRouteValidation)) return true
    if (hasPendingVerificationStatus(verificationStatus)) return true
    return false
}

fun hasPendingMobileMoneyRoute(beneficiary: Beneficiary): Boolean {
    if (afriexBeneficiaryDestinationRoute(beneficiary.type) != "MOBILE_MONEY") return false
    return hasPendingMobileMoneyRoute(
        type = beneficiary.type,
        isVerified = beneficiary.isVerified,
        accountRouteVerified = beneficiary.accountRouteVerified,
        providerRouteValidation = beneficiary.providerRouteValidation,
        verificationStatus = beneficiary.verificationStatus,
    )
}

fun hasPendingMobileMoneyRoute(method: PaymentMethod.MobileMoney): Boolean =
    hasPendingMobileMoneyRoute(
        type = "MOBILE_MONEY",
        isVerified = method.isVerified ||
            method.verificationStatus.trim().uppercase(Locale.US) == "VERIFIED",
        accountRouteVerified = method.accountRouteVerified,
        providerRouteValidation = method.providerRouteValidation,
        verificationStatus = method.verificationStatus,
    )

/** Ready to request a live quote / send to this saved mobile-money recipient. */
fun isMobileMoneyRecipientReadyToSend(beneficiary: Beneficiary): Boolean {
    if (afriexBeneficiaryDestinationRoute(beneficiary.type) != "MOBILE_MONEY") return true
    return !hasPendingMobileMoneyRoute(beneficiary)
}

/**
 * Ready for App User receive listing. Ownership or catalog confirmation alone
 * is not enough — both receive and route flags must be server-true and not pending.
 */
fun isMobileMoneyMethodReadyToReceive(method: PaymentMethod.MobileMoney): Boolean {
    if (!method.appUserReceiveRouteVerified) return false
    if (!method.accountRouteVerified) return false
    if (hasPendingRouteValidation(method.providerRouteValidation)) return false
    if (hasPendingVerificationStatus(method.verificationStatus)) return false
    return true
}

/** Funding still requires OTP ownership + VERIFIED + live deposit corridor (existing rule). */
fun isMobileMoneyMethodReadyToFund(method: PaymentMethod.MobileMoney): Boolean {
    if (!isRemittanceMobileMoneyRoute(method)) return false
    if (hasPendingMobileMoneyRoute(method)) return false
    if (!method.phoneOwnershipVerified) return false
    if (method.verificationStatus.trim().uppercase(Locale.US) != "VERIFIED") return false
    return afriexMobileMoneyDepositAvailability(method.country) == AfriexRailAvailability.LIVE
}

const val REMITTANCE_FUNDING_ROUTE = "REMITTANCE_FUNDING"
const val APP_USER_RECEIVE_ROUTE = "APP_USER_RECEIVE"

fun mobileMoneyRoutePurpose(method: PaymentMethod.MobileMoney): String =
    method.routePurpose.orEmpty().trim().uppercase(Locale.US)

/** Older records have no purpose and stay on the remittance funding list. */
fun isRemittanceMobileMoneyRoute(method: PaymentMethod.MobileMoney): Boolean {
    val purpose = mobileMoneyRoutePurpose(method)
    return purpose.isEmpty() || purpose == REMITTANCE_FUNDING_ROUTE
}

/** Only an explicit App User save, or an older record already marked as a receive route. */
fun isAppUserMobileMoneyRoute(method: PaymentMethod.MobileMoney): Boolean {
    val purpose = mobileMoneyRoutePurpose(method)
    if (purpose == APP_USER_RECEIVE_ROUTE) return true
    if (purpose == REMITTANCE_FUNDING_ROUTE) return false
    return method.appUserReceiveRouteVerified
}

fun isPendingRemittanceMobileMoneyMethod(method: PaymentMethod.MobileMoney): Boolean {
    if (!isRemittanceMobileMoneyRoute(method)) return false
    val verificationStatus = method.verificationStatus.trim().uppercase(Locale.US)
    val fundingReady = method.phoneOwnershipVerified &&
        verificationStatus == "VERIFIED" &&
        afriexMobileMoneyDepositAvailability(method.country) == AfriexRailAvailability.LIVE
    return !fundingReady
}

fun isPendingAppUserMobileMoneyMethod(method: PaymentMethod.MobileMoney): Boolean =
    isAppUserMobileMoneyRoute(method) && !isMobileMoneyMethodReadyToReceive(method)
