package com.example.volunteersApp.wallet

import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class SavedMobileMoneyRoutePurposeTest {
    private val remittance = PaymentMethod.MobileMoney(
        id = "mm-funding",
        phoneNumber = "+256700000001",
        network = "MTN",
        country = "Uganda",
        phoneOwnershipVerified = true,
        verificationStatus = "VERIFIED",
        accountRouteVerified = true,
        appUserReceiveRouteVerified = false,
        routePurpose = REMITTANCE_FUNDING_ROUTE,
    )

    private val appUser = PaymentMethod.MobileMoney(
        id = "mm-receive",
        phoneNumber = "+256700000001",
        network = "MTN",
        country = "Uganda",
        phoneOwnershipVerified = true,
        verificationStatus = "VERIFIED",
        accountRouteVerified = true,
        appUserReceiveRouteVerified = true,
        routePurpose = APP_USER_RECEIVE_ROUTE,
    )

    private val olderDualRole = PaymentMethod.MobileMoney(
        id = "mm-legacy",
        phoneNumber = "+256700000001",
        network = "MTN",
        country = "Uganda",
        phoneOwnershipVerified = true,
        verificationStatus = "VERIFIED",
        accountRouteVerified = true,
        appUserReceiveRouteVerified = true,
    )

    @Test
    fun remittanceAndAppUserSavesStayOnSeparateLists() {
        assertTrue(isRemittanceMobileMoneyRoute(remittance))
        assertFalse(isAppUserMobileMoneyRoute(remittance))
        assertTrue(isAppUserMobileMoneyRoute(appUser))
        assertFalse(isRemittanceMobileMoneyRoute(appUser))
    }

    @Test
    fun olderDualRoleNumberStaysOnBothListsUntilResaved() {
        assertTrue(isRemittanceMobileMoneyRoute(olderDualRole))
        assertTrue(isAppUserMobileMoneyRoute(olderDualRole))
    }

    @Test
    fun appUserReceiveNumberDoesNotFundRemittance() {
        assertFalse(isMobileMoneyMethodReadyToFund(appUser))
        assertTrue(isMobileMoneyMethodReadyToReceive(appUser))
    }
}
