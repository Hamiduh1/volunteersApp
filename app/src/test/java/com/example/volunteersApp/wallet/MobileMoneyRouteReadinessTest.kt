package com.example.volunteersApp.wallet

import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class MobileMoneyRouteReadinessTest {
    @Test
    fun registrationRequiresExplicitVerifiedRoute() {
        assertTrue(isMobileMoneyRegistrationRouteVerified(true, true))
        assertFalse(isMobileMoneyRegistrationRouteVerified(true, false))
        assertFalse(isMobileMoneyRegistrationRouteVerified(true, null))
        assertFalse(isMobileMoneyRegistrationRouteVerified(false, true))
    }

    private val confirmed = Beneficiary(
        id = "recipient-1",
        name = "Recipient",
        phone = "+256701799998",
        mobileNumber = "+256701799998",
        network = "MTN",
        institutionCode = "MTN",
        country = "Uganda",
        type = "MOBILE_MONEY",
        verificationStatus = "VERIFIED_AFRIEX_ROUTE_CUSTOMER_CONFIRMED",
        providerRouteValidation = "AFRIEX_NAME_LOOKUP_UNAVAILABLE",
        accountRouteVerified = true,
        isVerified = true,
        recipientDetailsConfirmed = true,
    )

    @Test
    fun customerConfirmedNoNameRouteIsReady() {
        assertTrue(isMobileMoneyRecipientReadyToSend(confirmed))
        assertTrue(confirmed.hasReusableProviderVerificationProof())
    }

    @Test
    fun pendingOrMissingFlagsCannotReuseVerification() {
        for (recipient in listOf(
            confirmed.copy(isVerified = false),
            confirmed.copy(accountRouteVerified = false),
            confirmed.copy(providerRouteValidation = MM_PENDING_ROUTE_VALIDATION),
            confirmed.copy(verificationStatus = MM_PENDING_ROUTE_RESOLUTION_STATUS),
            confirmed.copy(verificationStatus = MM_PENDING_PROVIDER_VERIFICATION_STATUS),
        )) {
            assertFalse(isMobileMoneyRecipientReadyToSend(recipient))
            assertFalse(recipient.hasReusableProviderVerificationProof())
        }
    }
}
