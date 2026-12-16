package com.example.volunteersApp.wallet

import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class UsBankFundingVisibilityTest {
    @Test
    fun registeredUsProfilesCanSeeUsBankLinking() {
        assertTrue(isRegisteredUsUser("United States"))
        assertTrue(isRegisteredUsUser("US"))
        assertTrue(isRegisteredUsUser("us"))
        assertTrue(isRegisteredUsUser("USA"))
        assertTrue(isRegisteredUsUser("United States of America"))
    }

    @Test
    fun africanAndOtherRegisteredCountriesHideUsBankLinking() {
        assertFalse(isRegisteredUsUser("Uganda"))
        assertFalse(isRegisteredUsUser("UG"))
        assertFalse(isRegisteredUsUser("Kenya"))
        assertFalse(isRegisteredUsUser("Nigeria"))
        assertFalse(isRegisteredUsUser("Ghana"))
        assertFalse(isRegisteredUsUser("Canada"))
        assertFalse(isRegisteredUsUser(""))
        assertFalse(isRegisteredUsUser(null))
    }
}
