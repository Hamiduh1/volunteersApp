package com.example.volunteersApp.wallet

import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class SavedRecipientVerificationMappingTest {
    private val saved = Beneficiary(
        id = "recipient-1",
        name = "Recipient",
        phone = "+256701799998",
        mobileNumber = "+256701799998",
        network = "MTN Uganda",
        country = "Uganda",
        type = "MOBILE_MONEY",
        verificationStatus = "PENDING_AFRIEX_ROUTE_RESOLUTION",
        isVerified = false,
        accountRouteVerified = false,
    )

    @Test
    fun callableProofFieldsMakeCustomerConfirmedRouteReusable() {
        val refreshed = saved.applySavedVerificationResult(
            mapOf(
                "recipientName" to "Recipient",
                "phone" to "+256701799998",
                "mobileNumber" to "+256701799998",
                "institutionName" to "MTN",
                "institutionCode" to "MTN",
                "country" to "Uganda",
                "type" to "MOBILE_MONEY",
                "verificationStatus" to "VERIFIED_AFRIEX_ROUTE_CUSTOMER_CONFIRMED",
                "providerRouteValidation" to "AFRIEX_NAME_LOOKUP_UNAVAILABLE",
                "accountNameVerified" to false,
                "accountRouteVerified" to true,
                "isVerified" to true,
                "recipientDetailsConfirmed" to true,
                "recipientNameConfirmationSource" to "CUSTOMER_CONFIRMED_NAME",
                "recipientNameConfirmedAtMs" to 1_700_000_000_000L,
                "providerVerifiedAtMs" to mapOf("_seconds" to 1_700_000_000L, "_nanoseconds" to 0),
                "recipientIdentityKey" to "MOBILE_MONEY:UG:MTN:256701799998",
            )
        )

        assertEquals("MTN", refreshed.institutionCode)
        assertTrue(refreshed.isVerified)
        assertTrue(refreshed.accountRouteVerified)
        assertTrue(isMobileMoneyRecipientReadyToSend(refreshed))
        assertTrue(refreshed.hasReusableProviderVerificationProof())
    }
}
