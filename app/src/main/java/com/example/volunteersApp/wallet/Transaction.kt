package com.example.volunteersApp.wallet

import com.google.firebase.firestore.DocumentId
import com.google.firebase.firestore.Exclude
import com.google.firebase.firestore.ServerTimestamp
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale

/**
 * Modernized, polymorphic data model for all financial activities.
 * This single data class represents every transaction type in the user's history,
 * including deposits, withdrawals, and all "Send Money" transfers.
 */
data class Transaction(
    @DocumentId
    val id: String = "",
    val title: String = "", // CORRECTED: Title should be a String
    val amount: Double = 0.0, // CORRECTED: Amount should be a Double
    val fee: Double = 0.0,
    val type: String = "DEBIT", // "DEBIT" or "CREDIT"
    val status: String = "COMPLETED", // "COMPLETED", "PENDING", "FAILED"
    @ServerTimestamp
    val timestamp: Date? = null,
    val source: String = "null", // e.g., "WALLET", "STRIPE_CARD", "MOBILE_MONEY"

    // Optional fields for additional context
    val note: String? = null,
    val targetCurrency: String? = null, // e.g., "UGX" for a mobile money transfer
    val creditedAmount: Double = 0.0,   // The final amount credited in the target currency
    val payoutRequestId: String? = null,
    val processedAt: Date? = null
) {
    @get:Exclude
    val formattedDate: String
        get() = timestamp?.let {
            SimpleDateFormat("MMM dd, yyyy 'at' hh:mm a", Locale.getDefault()).format(it)
        } ?: "Date unknown"
}

/**
 * Helper data class for the Fee Engine.
 * Must be defined before usage or as a top-level class.
 */


// --- DATA CLASSES (Defined at top-level) ---
data class TransactionFees(
    val platformProfit: Double = 0.0,
    val processorFee: Double = 0.0,
    val totalFees: Double = 0.0
)

data class Beneficiary(
    @DocumentId val id: String = "",
    val name: String = "",
    val phone: String = "",
    val network: String = "",
    val country: String = "",
    val isAppUser: Boolean = false,
    // --- ADD THESE MISSING FIELDS ---
    val mobileNumber: String? = null,
    val accountNumber: String? = null,
    val lastTransferAtMs: Long = 0L,
    val afriexCustomerId: String? = null,
    val providerCustomerId: String? = null,
    val mobileMoneyProviderCustomerId: String? = null,
    val afriexDestinationPaymentMethodId: String? = null,
    val providerDestinationPaymentMethodId: String? = null,
    val destinationId: String? = null,
    val institutionCode: String? = null,
    val providerInstitutionCode: String? = null,
    val afriexInstitutionCode: String? = null,
    val mobileMoneyInstitutionCode: String? = null,
    val verificationStatus: String? = null,
    // These route markers are written by the shared Functions backend. Keep
    // them when decoding so a bank beneficiary can never enter the mobile-money picker.
    val type: String? = null,
    val route: String? = null,
    val afriexPayoutRoute: String? = null,
    val providerChannel: String? = null,
    val afriexProviderChannel: String? = null,
    val bankName: String? = null,
    val institutionName: String? = null,
    val swiftBic: String? = null
)

sealed class PaymentMethod {
    abstract val id: String
    abstract val label: String
    abstract val isDefault: Boolean

    data class CreditCard(
        @DocumentId override val id: String = "",
        override val label: String = "",
        val cardHolderName: String = "",
        val cardNumber: String = "",
        val expiryDate: String = "",
        val brand: String = "",
        val last4: String = "",
        override val isDefault: Boolean = false,
        val externalAccountId: String? = null,
        val chargePaymentMethodId: String? = null,
        val stripePaymentMethodId: String? = null,
        val requiresRelinkForCharges: Boolean = false
    ) : PaymentMethod()

    data class BankAccount(
        @DocumentId override val id: String = "",
        override val label: String = "",
        val bankName: String = "",
        val accountHolderName: String = "",
        val accountNumber: String = "",
        val last4: String = "",
        val country: String = "",
        val currency: String = "",
        override val isDefault: Boolean = false,
        val externalAccountId: String? = null,
        val chargeSourceId: String? = null,
        val chargeSourceStatus: String? = null
    ) : PaymentMethod()

    data class MobileMoney(
        @DocumentId override val id: String = "",
        override val label: String = "",
        val phoneNumber: String = "",
        val network: String = "",
        val registeredName: String = "",
        val country: String = "",
        val dialCode: String = "",
        val currency: String = "",
        override val isDefault: Boolean = false,
        val verificationStatus: String = "UNVERIFIED",
        val phoneOwnershipVerified: Boolean = false,
        val lastVerificationError: String? = null
    ) : PaymentMethod()

    data class Unknown(
        @DocumentId override val id: String = "",
        override val label: String = "Unknown payment method",
        val type: String = "",
        override val isDefault: Boolean = false
    ) : PaymentMethod()
}
