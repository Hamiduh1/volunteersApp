package com.example.volunteersApp.wallet

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class TransferReceiptRecoveryTest {
    @Test
    fun collectionAndDeliveryKeepOneCustomerReference() {
        val collection = Transaction(
            id = "pending_collection_first",
            title = "Mobile Money Transfer",
            status = "PENDING_PROVIDER",
            payoutRequestId = "first",
            collectionRequestId = "first",
        )
        val delivery = Transaction(
            id = "delivery_transaction",
            title = "Mobile Money Transfer",
            status = "PENDING",
            payoutRequestId = "second",
            collectionRequestId = "first",
        )
        val rows = consolidateTransferActivity(listOf(collection, delivery))
        assertEquals(1, rows.size)
        assertEquals("first", rows.single().payoutRequestId)
    }

    @Test
    fun transactionIdIsNotUsedAsPayoutRequestId() {
        val receipt = Transaction(id = "transaction-only").toWalletReceiptUi()
        assertEquals("transaction-only", receipt.referenceLine)
        assertNull(receipt.payoutRequestId)
    }

    @Test
    fun recoveredReceiptShowsRecipientRatherThanFundingDetails() {
        val receipt = Transaction(
            recipientName = "Recipient",
            recipientPhone = "+256700000001",
            recipientNetwork = "MTN",
            payoutRequestId = "collection-id",
        ).toWalletReceiptUi()
        assertEquals("Recipient · MTN +256700000001", receipt.recipientLine)
        assertEquals("collection-id", receipt.payoutRequestId)
    }
}
