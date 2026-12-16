package com.example.volunteersApp.wallet

import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class AppUserReceiveReadinessTest {
    private fun ready(method: PaymentMethod): Boolean = when (method) {
        is PaymentMethod.MobileMoney -> method.payoutReady || method.appUserReceiveRouteVerified
        is PaymentMethod.BankAccount -> method.payoutReady || method.appUserReceiveRouteVerified
        else -> false
    }

    @Test
    fun unregisteredMemberShowsNoReadyDot() {
        val readiness = appUserReceiveReadinessFromMethods(
            registered = false,
            hasPayoutAccount = true,
            methods = listOf(
                PaymentMethod.MobileMoney(
                    id = "mm-1",
                    payoutReady = true,
                    appUserReceiveRouteVerified = true,
                )
            ),
            isReady = ::ready,
        )
        assertFalse(readiness.showGreenDot)
        assertFalse(readiness.showBlueDot)
    }

    @Test
    fun registeredMemberWithoutReadyRouteShowsNoReadyDot() {
        val readiness = appUserReceiveReadinessFromMethods(
            registered = true,
            hasPayoutAccount = false,
            methods = emptyList(),
            isReady = ::ready,
        )
        assertFalse(readiness.readyToReceive)
        assertFalse(readiness.showGreenDot)
        assertFalse(readiness.showBlueDot)
    }

    @Test
    fun readyMobileMoneyShowsGreenDot() {
        val readiness = appUserReceiveReadinessFromMethods(
            registered = true,
            hasPayoutAccount = true,
            methods = listOf(
                PaymentMethod.MobileMoney(
                    id = "mm-ready",
                    payoutReady = true,
                    appUserReceiveRouteVerified = true,
                )
            ),
            isReady = ::ready,
        )
        assertTrue(readiness.readyToReceive)
        assertTrue(readiness.showGreenDot)
        assertFalse(readiness.showBlueDot)
    }

    @Test
    fun readyBankShowsBlueDot() {
        val readiness = appUserReceiveReadinessFromMethods(
            registered = true,
            hasPayoutAccount = true,
            methods = listOf(
                PaymentMethod.BankAccount(
                    id = "bank-ready",
                    payoutReady = true,
                    appUserReceiveRouteVerified = true,
                )
            ),
            isReady = ::ready,
        )
        assertTrue(readiness.showBlueDot)
        assertFalse(readiness.showGreenDot)
    }

    @Test
    fun bothReadyRailsShowGreenAndBlueDots() {
        val readiness = appUserReceiveReadinessFromMethods(
            registered = true,
            hasPayoutAccount = true,
            methods = listOf(
                PaymentMethod.MobileMoney(
                    id = "mm-ready",
                    payoutReady = true,
                    appUserReceiveRouteVerified = true,
                ),
                PaymentMethod.BankAccount(
                    id = "swift-ready",
                    type = "SWIFT_BANK",
                    payoutReady = true,
                    appUserReceiveRouteVerified = true,
                ),
            ),
            isReady = ::ready,
        )
        assertTrue(readiness.showGreenDot)
        assertTrue(readiness.showBlueDot)
    }
}
