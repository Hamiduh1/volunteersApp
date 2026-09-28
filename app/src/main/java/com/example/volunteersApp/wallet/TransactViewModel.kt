package com.example.volunteersApp.wallet

import android.util.Log
import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewModelScope
import com.example.volunteersApp.models.User
import com.example.volunteersApp.firebase.FunctionsClient
import com.google.firebase.Firebase
import com.google.firebase.auth.FirebaseAuth
import com.google.firebase.auth.auth
import com.google.firebase.firestore.ListenerRegistration
import com.google.firebase.firestore.Query
import com.google.firebase.firestore.firestore
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Job
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.distinctUntilChanged
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch
import kotlinx.coroutines.tasks.await
import java.util.Date



enum class DestinationType {
    WALLET,
    CARD,
    BANK
}

data class TransferSupportContext(
    val userId: String,
    val timestamp: Date = Date(),
    val payoutRequestId: String? = null,
    /** Present when Afriex fails during beneficiary pre-check (no payout_requests doc yet). */
    val beneficiaryVerificationId: String? = null,
    val backendReason: String? = null
)

private class BeneficiaryVerificationRejected(
    val backendReason: String,
    val beneficiaryVerificationId: String?
) : Exception(backendReason)

data class LiveTransferQuote(
    val sourceAmount: Double,
    val sourceCurrency: String,
    val targetAmount: Double,
    val targetCurrency: String,
    val rate: Double,
    val fetchedAtMs: Long
) {
    fun asPayload(): Map<String, Any> = mapOf(
        "sourceAmount" to sourceAmount,
        "sourceCurrency" to sourceCurrency,
        "targetAmount" to targetAmount,
        "targetCurrency" to targetCurrency,
        "recipientAmount" to targetAmount,
        "rate" to rate,
        "fetchedAtMs" to fetchedAtMs
    )
}

data class TransactUiState(
    val currentBalance: Double = 0.0,
    val currentCurrency: String = "USD",
    val senderCountry: String = "United States",
    val paymentMethods: List<PaymentMethod> = emptyList(),
    val selectedPaymentMethod: PaymentMethod? = null,
    val selectedDestinationType: DestinationType = DestinationType.WALLET,
    val selectedRecipientMethod: PaymentMethod? = null,
    val recipientMethods: List<PaymentMethod> = emptyList(),
    val recipientHasPayoutAccount: Boolean = false,
    val supportedCountries: List<String> = emptyList(),
    val availableNetworks: List<String> = emptyList(),
    val selectedNetwork: String = "",
    val conversionSourceCurrency: String = "USD",
    val targetCurrency: String = "USD",
    val conversionRate: Double? = null,
    val isRateLoading: Boolean = false,
    val quoteRequestKey: String? = null,
    val quoteError: String? = null,
    val transferQuote: LiveTransferQuote? = null,
    val searchResults: List<User> = emptyList(),
    val beneficiaries: List<Beneficiary> = emptyList(),
    val filteredBeneficiaries: List<Beneficiary> = emptyList(),
    val recentTransactions: List<Transaction> = emptyList(),
    val pendingDeposits: List<Map<String, Any>> = emptyList(),
    val recipientCountry: String? = null,
    val isFirebaseReady: Boolean = false,
    val isProcessing: Boolean = false,
    val error: String? = null,
    val transferSupportContext: TransferSupportContext? = null
)

class TransactViewModel : ViewModel() {
    private val db = Firebase.firestore
    private val auth: FirebaseAuth = Firebase.auth // Use FirebaseAuth type

    private val _uiState = MutableStateFlow(TransactUiState())
    val uiState: StateFlow<TransactUiState> = _uiState.asStateFlow()

    // --- Listeners to manage for cleanup ---
    private var balanceListener: ListenerRegistration? = null
    private var methodsListener: ListenerRegistration? = null
    private var beneficiariesListener: ListenerRegistration? = null
    private var recentTxListener: ListenerRegistration? = null
    private var depositRequestsListener: ListenerRegistration? = null // ** ADDED **
    private var recipientMethodsListener: ListenerRegistration? = null
    private var recipientAccountListener: ListenerRegistration? = null
    private var rateJob: Job? = null
    private var rateRequestSerial = 0


    // --- EXPANDED: Africa Gateway Data ---

    init {
        // --- THIS IS THE FIX: React to authentication state changes ---
        viewModelScope.launch {
            auth.authStateFlow()
                .map { it?.uid }
                .distinctUntilChanged()
                .collect { userId ->
                    if (userId != null) {
                        _uiState.update { it.copy(isFirebaseReady = false, error = null) }
                        try {
                            auth.currentUser?.getIdToken(true)?.await()
                            _uiState.update { it.copy(isFirebaseReady = true, error = null) }
                        } catch (e: Exception) {
                            Log.e("TransactVM", "Initial token refresh failed.", e)
                            cleanupListeners()
                            _uiState.update {
                                it.copy(
                                    isFirebaseReady = false,
                                    error = "Authentication is still syncing. Please try again."
                                )
                            }
                            return@collect
                        }

                        // User is logged in, NOW it's safe to fetch all data.
                        fetchCurrentBalance(userId)
                        fetchPaymentMethods(userId)
                        loadBeneficiaries(userId)
                        listenForRecentTransactions(userId)
                        listenForDepositRequests(userId) // ** ADDED **
                    } else {
                        // User logged out, clean up all listeners and reset state.
                        cleanupListeners()
                        _uiState.value = TransactUiState(
                            supportedCountries = _uiState.value.supportedCountries,
                            isFirebaseReady = false
                        )
                    }
                }
        }
        _uiState.update { it.copy(supportedCountries = mobileMoneyCountries()) }
    }


    private fun cleanupListeners() {
        rateJob?.cancel()
        rateJob = null
        rateRequestSerial++
        balanceListener?.remove()
        methodsListener?.remove()
        beneficiariesListener?.remove()
        recentTxListener?.remove()
        depositRequestsListener?.remove() // ** ADDED **
        recipientMethodsListener?.remove()
        recipientAccountListener?.remove()
        balanceListener = null
        methodsListener = null
        beneficiariesListener = null
        recentTxListener = null
        depositRequestsListener = null // ** ADDED **
        recipientMethodsListener = null
        recipientAccountListener = null
    }

    private suspend fun ensureFirebaseReady(): Boolean {
        val user = auth.currentUser ?: return false
        if (_uiState.value.isFirebaseReady) return true

        return try {
            user.getIdToken(true).await()
            _uiState.update { it.copy(isFirebaseReady = true, error = null) }
            true
        } catch (e: Exception) {
            Log.e("TransactVM", "Token refresh failed while waiting for readiness.", e)
            _uiState.update { it.copy(isFirebaseReady = false) }
            false
        }
    }

    private fun isLikelyAfriexProviderBlock(message: String?): Boolean {
        val reason = message?.lowercase()?.trim().orEmpty()
        if (reason.isBlank()) return false
        return reason.contains("afriex") ||
            reason.contains("invalid_business_api_request") ||
            reason.contains("business api request") ||
            reason.contains("active-conf") ||
            (reason.contains("provider") && reason.contains("payout")) ||
            (reason.contains("payout") && reason.contains("not enabled")) ||
            (reason.contains("payout") && reason.contains("not supported")) ||
            (reason.contains("country") && reason.contains("not supported")) ||
            (reason.contains("corridor") && reason.contains("not enabled")) ||
            (reason.contains("corridor") && reason.contains("not supported"))
    }

    private fun extractPayoutRequestId(message: String?): String? {
        val raw = message?.trim().orEmpty()
        if (raw.isBlank()) return null
        val match = Regex(
            """payout(?:\s*request)?\s*id[:=\s]+([A-Za-z0-9_-]+)""",
            RegexOption.IGNORE_CASE
        ).find(raw)
        return match?.groupValues?.getOrNull(1)?.trim()?.takeIf { it.isNotBlank() }
    }

    fun clearTransferSupportContext() {
        _uiState.update { it.copy(transferSupportContext = null) }
    }

    fun afriexProviderBlockMessage(context: TransferSupportContext?): String {
        val reason = context?.backendReason?.trim().orEmpty()
        return if (reason.isNotBlank()) {
            "Afriex payout blocked: $reason"
        } else {
            "Afriex payout blocked for this transfer. Use the details below and contact support if it persists."
        }
    }

    fun afriexApiApprovalGuidance(context: TransferSupportContext?): String? {
        val reason = context?.backendReason?.lowercase()?.trim().orEmpty()
        if (reason.isBlank()) return null
        val looksLikeAfriexApiAccessBanner =
            reason.contains("api access is not approved") ||
                (reason.contains("complete api approval") && reason.contains("afriex"))
        val looksLikeBusinessApiRejection =
            looksLikeAfriexApiAccessBanner ||
                reason.contains("invalid_business_api_request") ||
                reason.contains("invalid business api request") ||
                reason.contains("invalid business api") ||
                reason.contains("this is an afriex business api rejection")
        if (looksLikeBusinessApiRejection) {
            val preface = if (!context?.beneficiaryVerificationId.isNullOrBlank()) {
                "This failed during beneficiary pre-check (before a payout was queued). "
            } else {
                ""
            }
            return preface + "Afriex returned a Business API error from the server. That often mismatches what account managers see (e.g. wrong live API key/base URL, or which API product is enabled). Share the full server message—including any HTTP method/path/status suffix—with Afriex support."
        }
        val looksLikeDashboardOnboarding =
            reason.contains("aoi") ||
                reason.contains("afriex dashboard") ||
                (reason.contains("pending") && reason.contains("approval") && reason.contains("afriex")) ||
                (reason.contains("not approved") && reason.contains("afriex") && !looksLikeAfriexApiAccessBanner)
        if (!looksLikeDashboardOnboarding) return null
        return "Afriex may still require API onboarding in the business dashboard for your account. An org admin should check the Afriex business dashboard for any pending API or compliance steps and confirm production credentials are configured in the backend."
    }

    fun setDestinationType(type: DestinationType) {
        _uiState.update {
            val isEligible = when (type) {
                DestinationType.WALLET -> true
                DestinationType.CARD -> hasReadyRecipientMethod(it.recipientMethods, DestinationType.CARD) && it.recipientHasPayoutAccount
                DestinationType.BANK -> hasReadyRecipientMethod(it.recipientMethods, DestinationType.BANK) && it.recipientHasPayoutAccount
            }
            val resolvedType = if (isEligible) type else DestinationType.WALLET
            it.copy(
                selectedDestinationType = resolvedType,
                selectedRecipientMethod = if (resolvedType == DestinationType.WALLET) null else it.selectedRecipientMethod,
                transferSupportContext = null
            )
        }
    }

    fun selectRecipientMethod(method: PaymentMethod?) {
        _uiState.update { it.copy(selectedRecipientMethod = method, transferSupportContext = null) }
    }

    fun loadRecipientMethods(recipientId: String) {
        recipientMethodsListener?.remove()
        recipientAccountListener?.remove()

        recipientAccountListener = db.collection("users").document(recipientId)
            .addSnapshotListener { snapshot, error ->
                if (error != null) {
                    Log.w("TransactVM", "Failed to load recipient payout account", error)
                    _uiState.update { normalizeRecipientPayoutState(it.copy(recipientHasPayoutAccount = false)) }
                    return@addSnapshotListener
                }

                val hasAccount = snapshot?.getString("payoutAccountId")?.isNotBlank() == true
                    || snapshot?.getString("stripeAccountId")?.isNotBlank() == true
                _uiState.update { normalizeRecipientPayoutState(it.copy(recipientHasPayoutAccount = hasAccount)) }
            }

        recipientMethodsListener = db.collection("users").document(recipientId)
            .collection("payment_methods")
            .addSnapshotListener { snapshot, error ->
                if (error != null) {
                    Log.w("TransactVM", "Failed to load recipient methods", error)
                    _uiState.update { it.copy(recipientMethods = emptyList()) }
                    return@addSnapshotListener
                }

                val methods = snapshot?.documents?.mapNotNull { doc ->
                    val externalAccountId = doc.getString("externalAccountId")
                        ?: doc.getString("stripeExternalAccountId")
                    when (doc.getString("type")) {
                        "BANK" -> doc.toObject(PaymentMethod.BankAccount::class.java)
                            ?.copy(id = doc.id, externalAccountId = externalAccountId)
                        "CARD" -> doc.toObject(PaymentMethod.CreditCard::class.java)
                            ?.copy(id = doc.id, externalAccountId = externalAccountId)
                        else -> null
                    }
                } ?: emptyList()

                _uiState.update { normalizeRecipientPayoutState(it.copy(recipientMethods = methods)) }
            }
    }

    private fun normalizeRecipientPayoutState(state: TransactUiState): TransactUiState {
        val canPayout = state.recipientHasPayoutAccount && hasReadyRecipientMethod(state.recipientMethods, null)
        if (canPayout || state.selectedDestinationType == DestinationType.WALLET) return state
        return state.copy(selectedDestinationType = DestinationType.WALLET, selectedRecipientMethod = null)
    }

    private fun hasReadyRecipientMethod(methods: List<PaymentMethod>, type: DestinationType?): Boolean {
        return methods.any { method ->
            val hasExternal = when (method) {
                is PaymentMethod.CreditCard -> !method.externalAccountId.isNullOrBlank()
                is PaymentMethod.BankAccount -> !method.externalAccountId.isNullOrBlank()
                else -> false
            }
            if (!hasExternal) return@any false
            when (type) {
                DestinationType.CARD -> method is PaymentMethod.CreditCard
                DestinationType.BANK -> method is PaymentMethod.BankAccount
                DestinationType.WALLET -> false
                null -> method is PaymentMethod.CreditCard || method is PaymentMethod.BankAccount
            }
        }
    }

    private fun normalizeCurrencyCode(rawCurrency: String?): String {
        val normalized = rawCurrency?.trim()?.uppercase()
        return if (!normalized.isNullOrBlank() && normalized.matches(Regex("^[A-Z]{3}$"))) {
            normalized
        } else {
            "USD"
        }
    }

    private fun isChargeReadyCard(method: PaymentMethod.CreditCard): Boolean {
        val hasChargeMethodId =
            !method.chargePaymentMethodId.isNullOrBlank() ||
                !method.stripePaymentMethodId.isNullOrBlank()
        return hasChargeMethodId && !method.requiresRelinkForCharges
    }

    private fun isAchReadyBankFundingMethod(method: PaymentMethod.BankAccount): Boolean {
        val sourceStatus = method.chargeSourceStatus?.trim()?.lowercase() ?: ""
        val hasVerifiedChargeSource =
            !method.chargeSourceId.isNullOrBlank() && sourceStatus == "verified"
        return hasVerifiedChargeSource
    }

    private fun isVerifiedMobileMoneyFundingMethod(method: PaymentMethod.MobileMoney): Boolean {
        val verificationStatus = method.verificationStatus.trim().uppercase()
        return method.phoneOwnershipVerified && verificationStatus == "VERIFIED"
    }

    private fun isFundingMethodEligible(method: PaymentMethod?): Boolean {
        return when (method) {
            is PaymentMethod.CreditCard -> isChargeReadyCard(method)
            is PaymentMethod.MobileMoney -> isVerifiedMobileMoneyFundingMethod(method)
            is PaymentMethod.BankAccount -> isAchReadyBankFundingMethod(method)
            else -> false
        }
    }

    private fun isExternalFundingSource(method: PaymentMethod?): Boolean {
        return isFundingMethodEligible(method)
    }

    private fun fetchCurrentBalance(userId: String) {
        balanceListener?.remove()
        balanceListener = db.collection("users").document(userId)
            .addSnapshotListener { snapshot, _ ->
                if (snapshot != null && snapshot.exists()) {
                    val wallet = snapshot.get("wallet") as? Map<*, *>
                    val balance = (wallet?.get("balance") as? Number)?.toDouble() ?: 0.0
                    val currency = normalizeCurrencyCode(wallet?.get("currency") as? String)
                    val profileCountry = snapshot.getString("country")
                        ?: java.util.Locale.getDefault().displayCountry
                        ?: "United States"
                    _uiState.update {
                        it.copy(
                            currentBalance = balance,
                            currentCurrency = currency,
                            senderCountry = profileCountry
                        )
                    }
                }
            }
    }

    // ** ADDED a new function to listen for deposit requests **
    private fun listenForDepositRequests(userId: String) {
        depositRequestsListener?.remove() // Clean up previous listener
        depositRequestsListener = db.collection("deposit_requests")
            .whereEqualTo("userId", userId) // Only get requests for the current user
            .addSnapshotListener { snapshots, error ->
                if (error != null) {
                    Log.w("TransactVM", "Failed to listen for deposit requests.", error)
                    return@addSnapshotListener
                }

                if (snapshots != null) {
                    val pending = snapshots.documents
                        .filter { it.getString("status") == "PENDING" }
                        .map { it.data ?: emptyMap() } // Get the data for pending requests

                    _uiState.update { it.copy(pendingDeposits = pending) }
                }
            }
    }

    private fun listenForRecentTransactions(userId: String) {
        recentTxListener?.remove()
        recentTxListener = db.collection("users").document(userId)
            .collection("transactions")
            .orderBy("timestamp", Query.Direction.DESCENDING)
            .limit(7)
            .addSnapshotListener { snapshot, error ->
                if (error != null) {
                    Log.w("TransactVM", "Listen for recent transactions failed.", error)
                    return@addSnapshotListener
                }
                val recent = snapshot?.toObjects(Transaction::class.java) ?: emptyList()
                Log.d(
                    "TransactVM",
                    "Recent transactions update: userId=$userId, count=${recent.size}"
                )
                _uiState.update { it.copy(recentTransactions = recent) }
            }
    }

    private fun fetchPaymentMethods(userId: String) {
        methodsListener?.remove()
        methodsListener = db.collection("users").document(userId).collection("payment_methods")
            .addSnapshotListener { snapshot, _ ->
                val list = snapshot?.documents?.mapNotNull { doc ->
                    when (doc.getString("type")) {
                        "BANK" -> doc.toObject(PaymentMethod.BankAccount::class.java)
                            ?.copy(id = doc.id)
                        "MOBILE_MONEY" -> doc.toObject(PaymentMethod.MobileMoney::class.java)
                            ?.copy(id = doc.id)
                        "CARD" -> doc.toObject(PaymentMethod.CreditCard::class.java)
                            ?.copy(id = doc.id)
                        else -> doc.toObject(PaymentMethod.Unknown::class.java)
                            ?.copy(id = doc.id)
                    }
                } ?: emptyList()
                _uiState.update { state ->
                    val selectedId = state.selectedPaymentMethod?.id
                    val selected = list.firstOrNull {
                        it.id == selectedId && isFundingMethodEligible(it)
                    }
                    state.copy(paymentMethods = list, selectedPaymentMethod = selected)
                }
            }
    }

    fun onRecipientSelected(user: User) {
        val recipientWallet = user.wallet
        val targetCurrency = normalizeCurrencyCode(recipientWallet?.get("currency") as? String)
        fetchRealExchangeRate(targetCurrency)
        _uiState.update { it.copy(recipientCountry = null, transferSupportContext = null) }
        viewModelScope.launch {
            try {
                val snapshot = db.collection("users").document(user.uid).get().await()
                val country = snapshot.getString("country")
                    ?: snapshot.getString("profileCountry")
                    ?: snapshot.getString("homeCountry")
                _uiState.update { it.copy(recipientCountry = country) }
            } catch (e: Exception) {
                Log.w("TransactVM", "Failed to resolve recipient country", e)
                _uiState.update { it.copy(recipientCountry = null) }
            }
        }
    }

    fun onBeneficiarySelected(beneficiary: Beneficiary) {
        Log.d("TransactVM", "👤 Beneficiary Selected: ${beneficiary.name}, country=${beneficiary.country}, network=${beneficiary.network}")
        val targetCurrency = targetCurrencyForRecipient(beneficiary)
        Log.d("TransactVM", "💱 Target currency resolved: $targetCurrency")

        // A beneficiary needs a corridor quote after an amount is entered. Do
        // not reuse the generic app-user FX endpoint for a payout route.
        rateJob?.cancel()
        rateRequestSerial += 1
        _uiState.update {
            it.copy(
                selectedNetwork = beneficiary.network,
                recipientCountry = beneficiary.country,
                conversionRate = null,
                conversionSourceCurrency = normalizeCurrencyCode(it.currentCurrency),
                targetCurrency = targetCurrency,
                isRateLoading = false,
                quoteRequestKey = null,
                quoteError = null,
                transferQuote = null,
                transferSupportContext = null
            )
        }
        Log.d("TransactVM", "✅ Beneficiary selection completed")
    }

    private fun targetCurrencyForRecipient(recipient: Any?): String {
        return when (recipient) {
            is Beneficiary -> normalizeCurrencyCode(countryCurrency(recipient.country))
            is User -> normalizeCurrencyCode(recipient.wallet?.get("currency") as? String)
            else -> normalizeCurrencyCode(_uiState.value.currentCurrency)
        }
    }

    fun hasLiveConversionForRecipient(recipient: Any?, amount: Double): Boolean {
        if (recipient !is Beneficiary || amount <= 0) return true
        val state = _uiState.value
        val expectedSource = normalizeCurrencyCode(state.currentCurrency)
        val currentSource = normalizeCurrencyCode(state.conversionSourceCurrency)
        val expectedTarget = targetCurrencyForRecipient(recipient)
        val currentTarget = normalizeCurrencyCode(state.targetCurrency)
        val quote = state.transferQuote ?: return false
        return !state.isRateLoading &&
            state.conversionRate != null &&
            currentSource == expectedSource &&
            currentTarget == expectedTarget &&
            quote.sourceCurrency == expectedSource &&
            quote.targetCurrency == expectedTarget &&
            kotlin.math.abs(quote.sourceAmount - amount) <= 0.03 &&
            quote.rate > 0 &&
            quote.targetAmount > 0 &&
            quote.fetchedAtMs > 0 &&
            state.quoteRequestKey == mobileMoneyQuoteRequestKey(recipient, amount, expectedSource, expectedTarget)
    }

    fun liveConversionStatusMessage(recipient: Any?, amount: Double): String? {
        if (recipient !is Beneficiary || amount <= 0 || hasLiveConversionForRecipient(recipient, amount)) {
            return null
        }
        val state = _uiState.value
        val requestKey = mobileMoneyQuoteRequestKey(
            recipient,
            amount,
            normalizeCurrencyCode(state.currentCurrency),
            targetCurrencyForRecipient(recipient)
        )
        if (state.quoteRequestKey == requestKey && !state.quoteError.isNullOrBlank()) {
            return state.quoteError
        }
        return if (_uiState.value.isRateLoading) {
            "Fetching live conversion rate..."
        } else {
            "Live conversion rate is required before sending to mobile money."
        }
    }

    fun ensureLiveConversionForRecipient(recipient: Any?, amount: Double) {
        if (recipient !is Beneficiary || amount <= 0) return
        val state = _uiState.value
        val expectedSource = normalizeCurrencyCode(state.currentCurrency)
        val currentSource = normalizeCurrencyCode(state.conversionSourceCurrency)
        val expectedTarget = targetCurrencyForRecipient(recipient)
        val currentTarget = normalizeCurrencyCode(state.targetCurrency)
        val needsSourceRefresh = currentSource != expectedSource
        val needsTargetRefresh = currentTarget != expectedTarget
        val needsMissingRateRefresh = (state.conversionRate == null || state.transferQuote == null) && !state.isRateLoading
        val quoteRequestKey = mobileMoneyQuoteRequestKey(recipient, amount, expectedSource, expectedTarget)
        val alreadyAttempted = state.quoteRequestKey == quoteRequestKey
        if ((needsSourceRefresh || needsTargetRefresh || needsMissingRateRefresh) && !alreadyAttempted) {
            fetchMobileMoneyTransferQuote(recipient, amount)
        }
    }

    fun refreshLiveConversionForRecipient(recipient: Any?, amount: Double) {
        if (recipient !is Beneficiary || amount <= 0) return
        rateJob?.cancel()
        rateRequestSerial += 1
        _uiState.update {
            it.copy(
                conversionRate = null,
                isRateLoading = false,
                quoteRequestKey = null,
                quoteError = null,
                transferQuote = null
            )
        }
        ensureLiveConversionForRecipient(recipient, amount)
    }

    private fun mobileMoneyQuoteRequestKey(
        beneficiary: Beneficiary,
        amount: Double,
        sourceCurrency: String,
        targetCurrency: String
    ): String {
        val fundingSource = when (_uiState.value.selectedPaymentMethod) {
            is PaymentMethod.MobileMoney -> "EXTERNAL_MOBILE_MONEY"
            is PaymentMethod.BankAccount -> "EXTERNAL_BANK"
            is PaymentMethod.CreditCard -> "EXTERNAL_CARD"
            null -> "MOBILE_MONEY"
        }
        return listOf(
            beneficiary.id.trim(),
            beneficiary.country.trim().uppercase(),
            beneficiary.network.trim().uppercase(),
            sourceCurrency,
            targetCurrency,
            "%.2f".format(java.util.Locale.US, amount),
            fundingSource
        ).joinToString("|")
    }

    private fun fetchMobileMoneyTransferQuote(beneficiary: Beneficiary, amount: Double) {
        val sourceCurrency = normalizeCurrencyCode(_uiState.value.currentCurrency)
        val targetCurrency = targetCurrencyForRecipient(beneficiary)
        val requestKey = mobileMoneyQuoteRequestKey(beneficiary, amount, sourceCurrency, targetCurrency)
        val fundingSourceType = when (_uiState.value.selectedPaymentMethod) {
            is PaymentMethod.MobileMoney -> "EXTERNAL_MOBILE_MONEY"
            is PaymentMethod.BankAccount -> "EXTERNAL_BANK"
            is PaymentMethod.CreditCard -> "EXTERNAL_CARD"
            null -> "MOBILE_MONEY"
        }
        rateJob?.cancel()
        val requestSerial = ++rateRequestSerial

        _uiState.update {
            it.copy(
                conversionRate = null,
                conversionSourceCurrency = sourceCurrency,
                targetCurrency = targetCurrency,
                isRateLoading = true,
                quoteRequestKey = requestKey,
                quoteError = null,
                transferQuote = null
            )
        }

        rateJob = viewModelScope.launch {
            try {
                if (!ensureFirebaseReady()) {
                    if (requestSerial != rateRequestSerial) return@launch
                    _uiState.update {
                        it.copy(isRateLoading = false, quoteError = "Authentication is still syncing. Please try again in a moment.")
                    }
                    return@launch
                }

                val resultMap = FunctionsClient.callMap(
                    "getWalletTransferQuote",
                    hashMapOf(
                        "amount" to amount,
                        "fromCurrency" to sourceCurrency,
                        "toCurrency" to targetCurrency,
                        "destinationCountry" to beneficiary.country.trim(),
                        "destinationRoute" to "MOBILE_MONEY",
                        "providerChannel" to "MOBILE_MONEY",
                        "fundingSourceType" to fundingSourceType
                    )
                )
                val appRate = (resultMap?.get("rate") as? Number)?.toDouble() ?: 0.0
                val quoteSourceAmount = (resultMap?.get("sourceAmount") as? Number)?.toDouble() ?: amount
                val quoteTargetAmount = (resultMap?.get("recipientAmount") as? Number)?.toDouble() ?: 0.0
                val quoteSourceCurrency = normalizeCurrencyCode(resultMap?.get("sourceCurrency") as? String ?: sourceCurrency)
                val quoteTargetCurrency = normalizeCurrencyCode(resultMap?.get("targetCurrency") as? String ?: targetCurrency)
                val fetchedAtMs = (resultMap?.get("fetchedAtMs") as? Number)?.toLong() ?: 0L
                if (requestSerial != rateRequestSerial) return@launch
                if (
                    appRate <= 0 ||
                    quoteTargetAmount <= 0 ||
                    quoteSourceCurrency != sourceCurrency ||
                    quoteTargetCurrency != targetCurrency ||
                    kotlin.math.abs(quoteSourceAmount - amount) > 0.03 ||
                    fetchedAtMs <= 0
                ) {
                    _uiState.update {
                        it.copy(
                            conversionRate = null,
                            isRateLoading = false,
                            quoteError = "Live transfer quote is incomplete. Refresh and try again.",
                            transferQuote = null
                        )
                    }
                    return@launch
                }
                _uiState.update {
                    it.copy(
                        conversionRate = appRate,
                        conversionSourceCurrency = sourceCurrency,
                        targetCurrency = targetCurrency,
                        isRateLoading = false,
                        quoteError = null,
                        transferQuote = LiveTransferQuote(
                            sourceAmount = quoteSourceAmount,
                            sourceCurrency = quoteSourceCurrency,
                            targetAmount = quoteTargetAmount,
                            targetCurrency = quoteTargetCurrency,
                            rate = appRate,
                            fetchedAtMs = fetchedAtMs
                        )
                    )
                }
            } catch (error: Exception) {
                if (error is CancellationException) throw error
                if (requestSerial != rateRequestSerial) return@launch
                Log.e("TransactVM", "Mobile money transfer quote failed", error)
                val message = error.message?.trim()?.takeIf { it.isNotEmpty() }
                    ?: "Live transfer quote is unavailable for this route. Refresh and try again."
                _uiState.update {
                    it.copy(
                        conversionRate = null,
                        conversionSourceCurrency = sourceCurrency,
                        targetCurrency = targetCurrency,
                        isRateLoading = false,
                        quoteError = message,
                        transferQuote = null
                    )
                }
            }
        }
    }

    fun fetchRealExchangeRate(targetCurrency: String) {
        val normalizedTargetCurrency = normalizeCurrencyCode(targetCurrency)
        val sourceCurrency = normalizeCurrencyCode(_uiState.value.currentCurrency)
        rateJob?.cancel()
        val requestSerial = ++rateRequestSerial

        if (sourceCurrency == normalizedTargetCurrency) {
            _uiState.update {
                it.copy(
                    conversionRate = 1.0,
                    conversionSourceCurrency = sourceCurrency,
                    targetCurrency = normalizedTargetCurrency,
                    isRateLoading = false
                )
            }
            return
        }

        _uiState.update {
            it.copy(
                conversionRate = null,
                conversionSourceCurrency = sourceCurrency,
                isRateLoading = true,
                targetCurrency = normalizedTargetCurrency
            )
        }

        rateJob = viewModelScope.launch {
            try {
                if (!ensureFirebaseReady()) {
                    if (requestSerial != rateRequestSerial) return@launch
                    _uiState.update {
                        it.copy(
                            conversionRate = null,
                            conversionSourceCurrency = sourceCurrency,
                            targetCurrency = normalizedTargetCurrency,
                            isRateLoading = false
                        )
                    }
                    return@launch
                }

                val data = hashMapOf(
                    "fromCurrency" to sourceCurrency,
                    "toCurrency" to normalizedTargetCurrency
                )

                val resultMap = FunctionsClient.callMap("getSecureExchangeRate", data)
                val appRate = (resultMap?.get("rate") as? Number)?.toDouble() ?: 0.0

                if (requestSerial != rateRequestSerial) return@launch
                if (appRate > 0) {
                    _uiState.update {
                        it.copy(
                            conversionRate = appRate,
                            conversionSourceCurrency = sourceCurrency,
                            targetCurrency = normalizedTargetCurrency,
                            isRateLoading = false
                        )
                    }
                } else {
                    _uiState.update {
                        it.copy(
                            conversionRate = null,
                            conversionSourceCurrency = sourceCurrency,
                            targetCurrency = normalizedTargetCurrency,
                            isRateLoading = false
                        )
                    }
                }
            } catch (e: Exception) {
                if (e is CancellationException) throw e
                if (requestSerial != rateRequestSerial) return@launch
                Log.e("TransactVM", "Rate fetch failed: ${e.message}", e)
                _uiState.update {
                    it.copy(
                        conversionRate = null,
                        conversionSourceCurrency = sourceCurrency,
                        targetCurrency = normalizedTargetCurrency,
                        isRateLoading = false
                    )
                }
            }
        }
    }

    fun onCountrySelected(countryName: String) {
        val networks = countryNetworks(countryName)
        val code = normalizeCurrencyCode(countryCurrency(countryName))
        _uiState.update {
            it.copy(
                availableNetworks = networks,
                selectedNetwork = networks.firstOrNull() ?: "",
                targetCurrency = code
            )
        }
        fetchRealExchangeRate(code)
    }

    fun searchRecipients(query: String) {
        val normalized = query.trim()
        if (normalized.length < 2) {
            _uiState.update { it.copy(searchResults = emptyList()) }
            return
        }
        viewModelScope.launch {
            try {
                val variants = listOf(
                    normalized,
                    normalized.lowercase(),
                    normalized.replaceFirstChar { it.uppercase() }
                ).distinct()

                val nameResults = variants.flatMap { variant ->
                    val snapshot = db.collection("users")
                        .whereGreaterThanOrEqualTo("name", variant)
                        .whereLessThanOrEqualTo("name", variant + "\uf8ff")
                        .limit(10)
                        .get()
                        .await()

                    snapshot.documents.mapNotNull { doc ->
                        doc.toObject(User::class.java)?.let { user ->
                            val resolvedUid = if (user.uid.isBlank()) doc.id else user.uid
                            user.copy(uid = resolvedUid)
                        }
                    }
                }

                val phoneResults = variants.flatMap { variant ->
                    val snapshot = db.collection("users")
                        .whereGreaterThanOrEqualTo("phoneNumber", variant)
                        .whereLessThanOrEqualTo("phoneNumber", variant + "\uf8ff")
                        .limit(10)
                        .get()
                        .await()

                    snapshot.documents.mapNotNull { doc ->
                        doc.toObject(User::class.java)?.let { user ->
                            val resolvedUid = if (user.uid.isBlank()) doc.id else user.uid
                            user.copy(uid = resolvedUid)
                        }
                    }
                }

                val combined = (nameResults + phoneResults)
                    .associateBy { it.uid }
                    .values
                    .take(10)

                _uiState.update { it.copy(searchResults = combined) }
            } catch (e: Exception) { Log.e("TransactVM", "Search failed", e) }
        }
    }

    private suspend fun createBeneficiaryVerificationId(
        beneficiaryPayload: Map<String, Any>,
        amount: Double? = null,
        reuseSavedRecipientVerification: Boolean = false,
        verificationPurpose: String? = null
    ): String {
        val verificationPayload = mutableMapOf<String, Any>("recipientBeneficiary" to beneficiaryPayload)
        if (amount != null && amount > 0.0) {
            verificationPayload["amount"] = amount
        }
        if (reuseSavedRecipientVerification) {
            // The backend rechecks ownership and the saved details fingerprint.
            // It does not rerun Afriex route resolution for an unchanged recipient.
            verificationPayload["reuseSavedRecipientVerification"] = true
        }
        verificationPurpose?.trim()?.takeIf { it.isNotEmpty() }?.let {
            verificationPayload["verificationPurpose"] = it
        }

        val verificationResult = FunctionsClient.callMap(
            "createBeneficiaryVerification",
            verificationPayload
        )

        val canProceed = verificationResult?.get("canProceed") as? Boolean ?: false
        val verificationId = verificationResult?.get("verificationId") as? String
        val reasonMessage = verificationResult?.get("reasonMessage") as? String
        val reasonCode = verificationResult?.get("reasonCode") as? String

        if (!canProceed || verificationId.isNullOrBlank()) {
            val message = reasonMessage
                ?: if (!reasonCode.isNullOrBlank()) {
                    "Beneficiary verification failed: $reasonCode"
                } else {
                    "Beneficiary verification failed. Please review recipient details."
                }
            throw BeneficiaryVerificationRejected(
                backendReason = message,
                beneficiaryVerificationId = verificationId?.trim()?.takeIf { it.isNotBlank() }
            )
        }

        return verificationId
    }

    /**
     * Mirrors iOS: a mobile money recipient is saved only after the provider
     * verification is approved. The backend creates the Firestore record, so
     * Android never writes an unverified beneficiary directly.
     */
    fun registerVerifiedMobileMoneyBeneficiary(
        beneficiary: Beneficiary,
        onComplete: (beneficiary: Beneficiary?, errorMessage: String?) -> Unit
    ) {
        viewModelScope.launch {
            _uiState.update { it.copy(isProcessing = true, error = null) }
            try {
                if (!ensureFirebaseReady()) {
                    onComplete(null, "Authentication is still syncing. Please try again in a moment.")
                    return@launch
                }

                val userId = auth.currentUser?.uid
                    ?: throw IllegalStateException("You must be logged in to save a recipient.")
                val name = beneficiary.name.trim()
                val country = beneficiary.country.trim()
                val network = beneficiary.network.trim()
                val phone = beneficiary.phone.trim()
                if (name.isBlank() || country.isBlank() || network.isBlank() || phone.isBlank()) {
                    throw IllegalArgumentException("Recipient name, country, network, and phone number are required.")
                }

                val beneficiaryId = db.collection("users").document(userId)
                    .collection("beneficiaries").document().id
                val verificationId = createBeneficiaryVerificationId(
                    beneficiaryPayload = mapOf(
                        "name" to name,
                        "country" to country,
                        "network" to network,
                        "phone" to phone,
                        "mobileNumber" to phone,
                        "accountNumber" to phone,
                        "type" to "MOBILE_MONEY"
                    ),
                    verificationPurpose = "RECIPIENT_REGISTRATION"
                )
                val result = FunctionsClient.callMap(
                    "applyApprovedBeneficiaryVerification",
                    mapOf(
                        "beneficiaryId" to beneficiaryId,
                        "verificationId" to verificationId
                    )
                )
                val status = (result?.get("verificationStatus") as? String)
                    ?.trim()
                    ?.uppercase()
                if (status != "VERIFIED") {
                    throw IllegalStateException(
                        "The payment partner could not verify this mobile money recipient. Check the number and network, then try again."
                    )
                }

                onComplete(
                    beneficiary.copy(
                        id = beneficiaryId,
                        mobileNumber = phone,
                        accountNumber = phone,
                        verificationStatus = "VERIFIED"
                    ),
                    null
                )
            } catch (cancelled: CancellationException) {
                throw cancelled
            } catch (error: Exception) {
                Log.e("TransactVM", "Mobile money beneficiary verification failed", error)
                onComplete(
                    null,
                    error.message?.takeIf { it.isNotBlank() }
                        ?: "We could not save this recipient. Please try again."
                )
            } finally {
                _uiState.update { it.copy(isProcessing = false) }
            }
        }
    }

    fun transfer(
        recipient: Any,
        amount: Double,
        destinationType: DestinationType,
        recipientMethod: PaymentMethod?,
        onComplete: (Boolean, String) -> Unit
    ) {
        if (auth.currentUser == null) {
            onComplete(false, "You must be logged in to transfer.")
            return
        }
        if (recipient is Beneficiary) {
            if (!hasLiveConversionForRecipient(recipient, amount)) {
                ensureLiveConversionForRecipient(recipient, amount)
                onComplete(
                    false,
                    liveConversionStatusMessage(recipient, amount)
                        ?: "Live conversion rate is required before sending to mobile money."
                )
                return
            }
        }

        val fundingSource = _uiState.value.selectedPaymentMethod
        if (fundingSource is PaymentMethod.MobileMoney && !isVerifiedMobileMoneyFundingMethod(fundingSource)) {
            onComplete(
                false,
                "This mobile money account is not verified yet. Complete a successful verification/deposit before using it."
            )
            return
        }
        if (fundingSource is PaymentMethod.BankAccount && !isAchReadyBankFundingMethod(fundingSource)) {
            onComplete(
                false,
                "This bank account is not verified for ACH funding. Re-link and verify it in Payment Methods."
            )
            return
        }
        if (fundingSource is PaymentMethod.CreditCard && !isChargeReadyCard(fundingSource)) {
            onComplete(
                false,
                "This card needs to be re-linked before it can fund transfers. Open Payment Methods and re-add it."
            )
            return
        }
        val externalFundingSelected = isExternalFundingSource(fundingSource)
        if (recipient is User && externalFundingSelected) {
            onComplete(false, "External funding is only available for beneficiary mobile money transfers.")
            return
        }
        if (!externalFundingSelected && amount > _uiState.value.currentBalance) {
            onComplete(false, "Insufficient wallet balance.")
            return
        }

        val fundingSourceType = when {
            recipient is Beneficiary && fundingSource is PaymentMethod.MobileMoney -> "EXTERNAL_MOBILE_MONEY"
            recipient is Beneficiary && fundingSource is PaymentMethod.BankAccount -> "EXTERNAL_BANK"
            recipient is Beneficiary && externalFundingSelected -> "EXTERNAL_CARD"
            recipient is Beneficiary -> "MOBILE_MONEY"
            else -> "WALLET"
        }

        val currentTransferQuote = if (recipient is Beneficiary) {
            _uiState.value.transferQuote
        } else {
            null
        }
        if (recipient is Beneficiary && currentTransferQuote == null) {
            onComplete(false, "Refresh the live transfer quote before sending money.")
            return
        }
        
        Log.d("TransactVM", "💳 Funding Source: fundingSource=${fundingSource?.javaClass?.simpleName}, type=$fundingSourceType, recipient=${recipient?.javaClass?.simpleName}")

        val beneficiaryPayload: Map<String, Any>? = if (recipient is Beneficiary) {
            mutableMapOf<String, Any>(
                "id" to recipient.id,
                "name" to recipient.name,
                "country" to recipient.country,
                "network" to recipient.network,
                "accountNumber" to recipient.phone,
                "mobileNumber" to recipient.phone,
                "type" to "MOBILE_MONEY",
                "route" to "MOBILE_MONEY",
                "afriexPayoutRoute" to "MOBILE_MONEY",
                "providerChannel" to "MOBILE_MONEY",
                "afriexProviderChannel" to "MOBILE_MONEY"
            ).apply {
                fun putIfNotBlank(key: String, value: String?) {
                    val clean = value?.trim()
                    if (!clean.isNullOrBlank()) this[key] = clean
                }
                putIfNotBlank("afriexCustomerId", recipient.afriexCustomerId)
                putIfNotBlank("providerCustomerId", recipient.providerCustomerId)
                putIfNotBlank("mobileMoneyProviderCustomerId", recipient.mobileMoneyProviderCustomerId)
                putIfNotBlank("afriexDestinationPaymentMethodId", recipient.afriexDestinationPaymentMethodId)
                putIfNotBlank("providerDestinationPaymentMethodId", recipient.providerDestinationPaymentMethodId)
                putIfNotBlank("destinationId", recipient.destinationId)
                putIfNotBlank("institutionCode", recipient.institutionCode)
                putIfNotBlank("providerInstitutionCode", recipient.providerInstitutionCode)
                putIfNotBlank("afriexInstitutionCode", recipient.afriexInstitutionCode)
                putIfNotBlank("mobileMoneyInstitutionCode", recipient.mobileMoneyInstitutionCode)
            }
        } else {
            null
        }

        val data = mutableMapOf<String, Any>(
            "amount" to amount,
            "fundingSourceType" to fundingSourceType,
            "destinationType" to destinationType.name
        )

        when (recipient) {
            is User -> data["recipientId"] = recipient.uid
            is Beneficiary -> {
                data["recipientBeneficiary"] = beneficiaryPayload
                    ?: throw IllegalStateException("Beneficiary details are missing.")
                data["destinationRoute"] = "MOBILE_MONEY"
                data["localQuote"] = requireNotNull(currentTransferQuote).asPayload()
            }
            else -> {
                onComplete(false, "Invalid recipient type.")
                return
            }
        }

        if (recipient is User && destinationType != DestinationType.WALLET) {
            if (recipientMethod == null) {
                onComplete(false, "Select a recipient payout method.")
                return
            }

            val externalAccountId = when (recipientMethod) {
                is PaymentMethod.BankAccount -> recipientMethod.externalAccountId
                is PaymentMethod.CreditCard -> recipientMethod.externalAccountId
                else -> null
            }?.takeIf { it.isNotBlank() }

            val recipientMethodIdentifier = recipientMethod.id.takeIf { it.isNotBlank() } ?: externalAccountId
            if (recipientMethodIdentifier.isNullOrBlank()) {
                onComplete(false, "Recipient payout method is invalid. Re-select payout method and try again.")
                return
            }

            data["recipientPaymentMethodId"] = recipientMethodIdentifier
            if (!externalAccountId.isNullOrBlank()) {
                data["recipientExternalAccountId"] = externalAccountId
            }
        }

        if (
            fundingSourceType == "EXTERNAL_CARD" ||
            fundingSourceType == "EXTERNAL_MOBILE_MONEY" ||
            fundingSourceType == "EXTERNAL_BANK"
        ) {
            val fundingMethodId = _uiState.value.selectedPaymentMethod?.id
            if (fundingMethodId.isNullOrBlank()) {
                onComplete(
                    false,
                    when (fundingSourceType) {
                        "EXTERNAL_MOBILE_MONEY" -> "Select a verified mobile money funding source."
                        "EXTERNAL_BANK" -> "Select an ACH-enabled bank funding source."
                        else -> "Select a funding card."
                    }
                )
                return
            }
            data["fundingPaymentMethodId"] = fundingMethodId
            data["prioritizeExternalFunding"] = true
        }

        viewModelScope.launch {
            _uiState.update { it.copy(isProcessing = true, transferSupportContext = null) }
            try {
                if (!ensureFirebaseReady()) {
                    onComplete(false, "Authentication is still syncing. Please try again in a moment.")
                    return@launch
                }

                if (beneficiaryPayload != null) {
                    Log.d("TransactVM", "Creating beneficiary verification before initiateTransfer.")
                    val reuseSavedRecipientVerification = recipient is Beneficiary &&
                        recipient.verificationStatus?.trim()?.uppercase() == "VERIFIED"
                    val verificationId = createBeneficiaryVerificationId(
                        beneficiaryPayload,
                        amount,
                        reuseSavedRecipientVerification
                    )
                    data["beneficiaryVerificationId"] = verificationId
                    Log.d("TransactVM", "Beneficiary verification approved: $verificationId")
                }

                val resultMap = FunctionsClient.callMap("initiateTransfer", data)
                val committedBalance = (resultMap?.get("senderNewBalance") as? Number)?.toDouble()
                if (committedBalance != null) {
                    _uiState.update { it.copy(currentBalance = committedBalance) }
                }
                val message = resultMap?.get("message") as? String ?: "Transfer completed."
                onComplete(true, message)
            } catch (e: BeneficiaryVerificationRejected) {
                Log.e("TransactVM", "Beneficiary verification rejected before initiateTransfer", e)
                val errorMessage = e.backendReason
                if (isLikelyAfriexProviderBlock(errorMessage)) {
                    _uiState.update {
                        it.copy(
                            transferSupportContext = TransferSupportContext(
                                userId = auth.currentUser?.uid.orEmpty(),
                                payoutRequestId = extractPayoutRequestId(errorMessage),
                                beneficiaryVerificationId = e.beneficiaryVerificationId,
                                backendReason = errorMessage
                            )
                        )
                    }
                    onComplete(false, "Afriex payout blocked. Review the support details shown on screen.")
                } else {
                    onComplete(false, errorMessage)
                }
            } catch (e: Exception) {
                Log.e("TransactVM", "Cloud Function 'initiateTransfer' failed", e)
                val errorMessage = (e as? com.google.firebase.functions.FirebaseFunctionsException)?.message
                    ?: e.message
                    ?: "An unexpected error occurred."
                if (isLikelyAfriexProviderBlock(errorMessage)) {
                    _uiState.update {
                        it.copy(
                            transferSupportContext = TransferSupportContext(
                                userId = auth.currentUser?.uid.orEmpty(),
                                payoutRequestId = extractPayoutRequestId(errorMessage),
                                beneficiaryVerificationId = null,
                                backendReason = errorMessage
                            )
                        )
                    }
                    onComplete(false, "Afriex payout blocked. Review the support details shown on screen.")
                } else {
                    onComplete(false, errorMessage)
                }
            } finally {
                _uiState.update { it.copy(isProcessing = false) }
            }
        }
    }

    private var allBeneficiaries: List<Beneficiary> = emptyList()

    private fun sortBeneficiariesByRecency(items: List<Beneficiary>): List<Beneficiary> {
        return items.sortedWith(
            compareByDescending<Beneficiary> { it.lastTransferAtMs }
                .thenBy { it.name.lowercase() }
        )
    }

    private fun isBankBeneficiary(beneficiary: Beneficiary): Boolean {
        fun normalized(value: String?): String = value
            ?.trim()
            ?.uppercase()
            ?.replace(Regex("[\\s-]+"), "_")
            .orEmpty()

        val routeMarkers = listOf(
            normalized(beneficiary.type),
            normalized(beneficiary.route),
            normalized(beneficiary.afriexPayoutRoute),
            normalized(beneficiary.providerChannel),
            normalized(beneficiary.afriexProviderChannel),
            normalized(beneficiary.network)
        )
        if (routeMarkers.any { it == "BANK" || it == "BANK_ACCOUNT" || it == "SWIFT" || it == "WIRE" }) {
            return true
        }

        // Preserve compatibility with older iOS-created bank beneficiaries that
        // may not yet have all route markers populated.
        return !beneficiary.bankName.isNullOrBlank() ||
            !beneficiary.institutionName.isNullOrBlank() ||
            !beneficiary.swiftBic.isNullOrBlank()
    }

    private fun loadBeneficiaries(userId: String) {
        beneficiariesListener?.remove()
        beneficiariesListener = db.collection("users").document(userId).collection("beneficiaries")
            .addSnapshotListener { snapshot, error ->
                if (error != null) {
                    Log.e("TransactVM", "Failed to load beneficiaries", error)
                    return@addSnapshotListener
                }

                allBeneficiaries = snapshot?.documents?.mapNotNull { doc ->
                    doc.toObject(Beneficiary::class.java)?.copy(id = doc.id)
                }?.filter { !isBankBeneficiary(it) }
                    ?.let { sortBeneficiariesByRecency(it) } ?: emptyList()

                _uiState.update {
                    it.copy(
                        beneficiaries = allBeneficiaries,
                        filteredBeneficiaries = allBeneficiaries
                    )
                }
            }
    }

    fun filterBeneficiaries(query: String) {
        val filtered = if (query.isBlank()) {
            allBeneficiaries
        } else {
            allBeneficiaries.filter {
                it.name.contains(query, ignoreCase = true) || it.phone.contains(query)
            }
        }
        _uiState.update {
            it.copy(
                beneficiaries = allBeneficiaries,
                filteredBeneficiaries = filtered
            )
        }
    }

    override fun onCleared() {
        super.onCleared()
        cleanupListeners()
    }
    fun selectPaymentMethod(m: PaymentMethod?) {
        _uiState.update { it.copy(selectedPaymentMethod = m, transferSupportContext = null) }
    }

    fun autoSelectFundingForBeneficiary(recipient: Any?, amount: Double) {
        if (recipient !is Beneficiary) return
        if (amount <= 0) return

        val balance = _uiState.value.currentBalance
        if (amount <= balance) {
            return
        }

        if (isExternalFundingSource(_uiState.value.selectedPaymentMethod)) {
            return
        }

        val methods = _uiState.value.paymentMethods
        val preferred = methods.firstOrNull {
            it.isDefault && isFundingMethodEligible(it)
        } ?: methods.firstOrNull {
            isFundingMethodEligible(it)
        }

        if (preferred != null) {
            _uiState.update { it.copy(selectedPaymentMethod = preferred) }
        }
    }
}
