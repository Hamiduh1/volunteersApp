package com.example.volunteersApp.wallet

import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class TransferPayloadTest {
    @Test
    fun mobileMoneyVerificationRepeatsCanonicalRecipientIdentityAtTopLevel() {
        val payload = RecipientBeneficiaryPayload(
            name = "  Jane Doe  ",
            accountNumber = "+256712345678",
            bankCode = "MTN_UG",
            country = " Uganda ",
            mobileNumber = "+256712345678",
            network = " MTN Uganda ",
        )

        val request = payload.toMobileMoneyVerificationRequestMap(
            amount = 10.0,
            reuseSavedRecipientVerification = false,
        )

        assertEquals("MOBILE_MONEY", request["type"])
        assertEquals("Jane Doe", request["name"])
        assertEquals("Uganda", request["country"])
        assertEquals("+256712345678", request["phone"])
        assertEquals("+256712345678", request["mobileNumber"])
        assertEquals("+256712345678", request["accountNumber"])
        assertEquals("MTN Uganda", request["network"])
        assertEquals("MTN_UG", request["institutionCode"])
        assertTrue(request["recipientBeneficiary"] is Map<*, *>)
    }

    @Test
    fun savedVerifiedRecipientCarriesItsIdWhenReuseIsRequested() {
        val payload = RecipientBeneficiaryPayload(
            id = "saved-recipient-id",
            name = "Jane Doe",
            accountNumber = "+256712345678",
            bankCode = "MTN_UG",
            country = "Uganda",
            mobileNumber = "+256712345678",
            network = "MTN Uganda",
        )

        val request = payload.toMobileMoneyVerificationRequestMap(
            amount = 10.0,
            reuseSavedRecipientVerification = true,
        )
        val nested = request["recipientBeneficiary"] as Map<*, *>

        assertEquals("saved-recipient-id", request["beneficiaryId"])
        assertEquals("saved-recipient-id", nested["id"])
        assertEquals(true, request["reuseSavedRecipientVerification"])
    }

    @Test
    fun successfulUsBankQuoteKeepsAnOmittedProviderFeeAsZero() {
        val quote = WalletTransferQuote.fromMap(
            mapOf(
                "quoteId" to "quote-us-bank",
                "amount" to 25.0,
                "fxRate" to 1.0,
                "recipientAmount" to 25.0,
                "recipientCurrency" to "USD",
                "transferFeeUsd" to 0.0,
                "transferFeeAmount" to 0.0,
                "providerFeeUsd" to 0.0,
                "ownerFeeUsd" to 0.0,
                "topUpFeeUsd" to 0.50,
                "fundingFeeAmount" to 0.50,
                "totalFee" to 0.50,
                "corridorFee" to 0.50,
                "totalDebit" to 25.50,
                "debitCurrency" to "USD",
            )
        )

        assertEquals(0.50, quote?.corridorFee ?: -1.0, 0.001)
        assertEquals(0.0, quote?.transferFeeAmount ?: -1.0, 0.001)
        assertEquals(0.0, quote?.customerTransferFee() ?: -1.0, 0.001)
        assertEquals(0.50, quote?.customerTopUpFee() ?: -1.0, 0.001)
        assertEquals(0.50, quote?.customerTotalFee() ?: -1.0, 0.001)
        assertEquals(25.50, quote?.resolvedTotalDebit(25.0) ?: -1.0, 0.001)
    }
}
