package com.example.volunteersApp.wallet

import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class PlatformFeePaymentChoiceTest {
    @Test
    fun stripeIsAnExplicitChoice() {
        assertEquals(mapOf("paymentRail" to "STRIPE"), PlatformFeePaymentChoice.Stripe.toPayload())
    }

    @Test
    fun mobileMoneyCarriesItsSelectedMethod() {
        val choice = PlatformFeePaymentChoice(PlatformFeePaymentRail.MOBILE_MONEY, "  method-1  ")
        assertTrue(choice.isMobileMoney)
        assertEquals(
            mapOf("paymentRail" to "MOBILE_MONEY", "paymentMethodId" to "method-1"),
            choice.toPayload(),
        )
    }

    @Test(expected = IllegalArgumentException::class)
    fun missingMobileMoneyMethodCannotFallBackToStripe() {
        PlatformFeePaymentChoice(PlatformFeePaymentRail.MOBILE_MONEY).toPayload()
    }
}
