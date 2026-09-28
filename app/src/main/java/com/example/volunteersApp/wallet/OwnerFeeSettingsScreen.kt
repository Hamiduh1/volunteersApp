package com.example.volunteersApp.wallet

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material.icons.filled.Refresh
import androidx.compose.material.icons.filled.Tune
import androidx.compose.material3.Button
import androidx.compose.material3.Card
import androidx.compose.material3.CardDefaults
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Scaffold
import androidx.compose.material3.SnackbarHost
import androidx.compose.material3.SnackbarHostState
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.TopAppBar
import androidx.compose.material3.TopAppBarDefaults
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.unit.dp
import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewModelScope
import androidx.lifecycle.viewmodel.compose.viewModel
import com.example.volunteersApp.firebase.FunctionsClient
import com.google.firebase.Firebase
import com.google.firebase.firestore.firestore
import com.google.firebase.functions.FirebaseFunctionsException
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch
import kotlinx.coroutines.tasks.await

private val AdminPurple = Color(0xFF7E57C2)
private val AdminPurpleLight = Color(0xFFEDE7F6)

private data class FeeSnapshot(
    val blindDateFeeUsd: String,
    val agentAuthorizationFeeUsd: String,
    val adPostFeeUsd: String,
    val forexProfitMargin: String,
    val stripeForexDepositProfitMargin: String,
    val mobileMoneyHiddenFeeRate: String,
    val eventTicketOwnerFeeRate: String,
    val marketplacePlatinumFeeRate: String,
    val garageSaleFeeRate: String,
    val walletExternalCurrencyChangeFeeRate: String
)

private data class OwnerFeeSettingsUiState(
    val blindDateFeeUsd: String = "10.0",
    val agentAuthorizationFeeUsd: String = "1.0",
    val adPostFeeUsd: String = "1.0",
    val forexProfitMargin: String = "0.010",
    val stripeForexDepositProfitMargin: String = "0.005",
    val mobileMoneyHiddenFeeRate: String = "0.0",
    val eventTicketOwnerFeeRate: String = "0.05",
    val marketplacePlatinumFeeRate: String = "0.02",
    val garageSaleFeeRate: String = "0.02",
    val walletExternalCurrencyChangeFeeRate: String = "0.01",
    val lastLoaded: FeeSnapshot? = null,
    val isLoading: Boolean = false,
    val isSaving: Boolean = false,
    val statusMessage: String? = null,
    val errorMessage: String? = null
) {
    fun toSnapshot(): FeeSnapshot = FeeSnapshot(
        blindDateFeeUsd = blindDateFeeUsd,
        agentAuthorizationFeeUsd = agentAuthorizationFeeUsd,
        adPostFeeUsd = adPostFeeUsd,
        forexProfitMargin = forexProfitMargin,
        stripeForexDepositProfitMargin = stripeForexDepositProfitMargin,
        mobileMoneyHiddenFeeRate = mobileMoneyHiddenFeeRate,
        eventTicketOwnerFeeRate = eventTicketOwnerFeeRate,
        marketplacePlatinumFeeRate = marketplacePlatinumFeeRate,
        garageSaleFeeRate = garageSaleFeeRate,
        walletExternalCurrencyChangeFeeRate = walletExternalCurrencyChangeFeeRate
    )

    val hasUnsavedChanges: Boolean
        get() {
            val loaded = lastLoaded ?: return false
            return loaded != toSnapshot()
        }
}

private data class ParsedFees(
    val blindDateFeeUsd: Double,
    val agentAuthorizationFeeUsd: Double,
    val adPostFeeUsd: Double,
    val forexProfitMargin: Double,
    val stripeForexDepositProfitMargin: Double,
    val mobileMoneyHiddenFeeRate: Double,
    val eventTicketOwnerFeeRate: Double,
    val marketplacePlatinumFeeRate: Double,
    val garageSaleFeeRate: Double,
    val walletExternalCurrencyChangeFeeRate: Double
)

private class OwnerFeeSettingsViewModel : ViewModel() {
    private val db = Firebase.firestore
    private val _uiState = MutableStateFlow(OwnerFeeSettingsUiState(isLoading = true))
    val uiState = _uiState.asStateFlow()

    init {
        refresh()
    }

    fun refresh() {
        viewModelScope.launch {
            _uiState.update { it.copy(isLoading = true, errorMessage = null, statusMessage = null) }
            try {
                val snapshot = db.collection("app_config").document("fee_settings").get().await()
                val data = snapshot.data ?: emptyMap<String, Any>()
                _uiState.update {
                    it.copy(
                        blindDateFeeUsd = data.number("blindDateFeeUsd", 10.0).feeString(),
                        agentAuthorizationFeeUsd = data.number("agentAuthorizationFeeUsd", 1.0).feeString(),
                        adPostFeeUsd = data.number("adPostFeeUsd", 1.0).feeString(),
                        forexProfitMargin = data.number("forexProfitMargin", 0.010).feeString(),
                        stripeForexDepositProfitMargin = data.number("stripeForexDepositProfitMargin", 0.005).feeString(),
                        mobileMoneyHiddenFeeRate = data.number("mobileMoneyHiddenFeeRate", 0.0).feeString(),
                        eventTicketOwnerFeeRate = data.number("eventTicketOwnerFeeRate", 0.05).feeString(),
                        marketplacePlatinumFeeRate = data.number("marketplacePlatinumFeeRate", 0.02).feeString(),
                        garageSaleFeeRate = data.number("garageSaleFeeRate", 0.02).feeString(),
                        walletExternalCurrencyChangeFeeRate = data.number("walletExternalCurrencyChangeFeeRate", 0.01).feeString(),
                        isLoading = false,
                        lastLoaded = null,
                        statusMessage = "Fee settings loaded."
                    ).let { s ->
                        s.copy(lastLoaded = s.toSnapshot())
                    }
                }
            } catch (e: Exception) {
                _uiState.update {
                    it.copy(
                        isLoading = false,
                        errorMessage = e.message ?: "Failed to load fee settings."
                    )
                }
            }
        }
    }

    fun onBlindDateFeeChange(value: String) = _uiState.update { it.copy(blindDateFeeUsd = value) }
    fun onAgentAuthorizationFeeChange(value: String) = _uiState.update { it.copy(agentAuthorizationFeeUsd = value) }
    fun onAdPostFeeChange(value: String) = _uiState.update { it.copy(adPostFeeUsd = value) }
    fun onForexMarginChange(value: String) = _uiState.update { it.copy(forexProfitMargin = value) }
    fun onStripeForexMarginChange(value: String) = _uiState.update { it.copy(stripeForexDepositProfitMargin = value) }
    fun onMobileMoneyFeeChange(value: String) = _uiState.update { it.copy(mobileMoneyHiddenFeeRate = value) }
    fun onEventTicketOwnerRateChange(value: String) = _uiState.update { it.copy(eventTicketOwnerFeeRate = value) }
    fun onMarketplacePlatinumRateChange(value: String) = _uiState.update { it.copy(marketplacePlatinumFeeRate = value) }
    fun onGarageSaleRateChange(value: String) = _uiState.update { it.copy(garageSaleFeeRate = value) }
    fun onWalletExternalCurrencyRateChange(value: String) =
        _uiState.update { it.copy(walletExternalCurrencyChangeFeeRate = value) }

    fun clearTransientMessages() {
        _uiState.update { it.copy(statusMessage = null, errorMessage = null) }
    }

    fun restoreLastLoaded() {
        val loaded = _uiState.value.lastLoaded ?: return
        _uiState.update {
            it.copy(
                blindDateFeeUsd = loaded.blindDateFeeUsd,
                agentAuthorizationFeeUsd = loaded.agentAuthorizationFeeUsd,
                adPostFeeUsd = loaded.adPostFeeUsd,
                forexProfitMargin = loaded.forexProfitMargin,
                stripeForexDepositProfitMargin = loaded.stripeForexDepositProfitMargin,
                mobileMoneyHiddenFeeRate = loaded.mobileMoneyHiddenFeeRate,
                eventTicketOwnerFeeRate = loaded.eventTicketOwnerFeeRate,
                marketplacePlatinumFeeRate = loaded.marketplacePlatinumFeeRate,
                garageSaleFeeRate = loaded.garageSaleFeeRate,
                walletExternalCurrencyChangeFeeRate = loaded.walletExternalCurrencyChangeFeeRate,
                statusMessage = null,
                errorMessage = null
            )
        }
    }

    fun applyDefaults() {
        _uiState.update {
            it.copy(
                blindDateFeeUsd = "10.0",
                agentAuthorizationFeeUsd = "1.0",
                adPostFeeUsd = "1.0",
                forexProfitMargin = "0.010",
                stripeForexDepositProfitMargin = "0.005",
                mobileMoneyHiddenFeeRate = "0.0",
                eventTicketOwnerFeeRate = "0.05",
                marketplacePlatinumFeeRate = "0.02",
                garageSaleFeeRate = "0.02",
                walletExternalCurrencyChangeFeeRate = "0.01",
                statusMessage = null,
                errorMessage = null
            )
        }
    }

    fun validationMessage(): String? {
        val parsed = parseAll() ?: return "Enter valid numbers for every field."
        if (parsed.blindDateFeeUsd < 0 || parsed.agentAuthorizationFeeUsd < 0 || parsed.adPostFeeUsd < 0) {
            return "USD fees cannot be negative."
        }
        val rates = listOf(
            parsed.forexProfitMargin,
            parsed.stripeForexDepositProfitMargin,
            parsed.mobileMoneyHiddenFeeRate,
            parsed.eventTicketOwnerFeeRate,
            parsed.marketplacePlatinumFeeRate,
            parsed.garageSaleFeeRate,
            parsed.walletExternalCurrencyChangeFeeRate
        )
        if (rates.any { it < 0 || it > 1 }) {
            return "Rate and margin values must be between 0 and 1 (e.g. 0.05 = 5%)."
        }
        return null
    }

    val canSave: Boolean
        get() {
            val s = _uiState.value
            return !s.isLoading && !s.isSaving && s.hasUnsavedChanges && validationMessage() == null
        }

    fun save() {
        val parsed = parseAll()
        if (parsed == null) {
            _uiState.update { it.copy(errorMessage = "Enter valid numbers for all fee settings.") }
            return
        }
        validationMessage()?.let { msg ->
            _uiState.update { it.copy(errorMessage = msg) }
            return
        }

        val payload = mapOf(
            "blindDateFeeUsd" to parsed.blindDateFeeUsd,
            "agentAuthorizationFeeUsd" to parsed.agentAuthorizationFeeUsd,
            "adPostFeeUsd" to parsed.adPostFeeUsd,
            "forexProfitMargin" to parsed.forexProfitMargin,
            "stripeForexDepositProfitMargin" to parsed.stripeForexDepositProfitMargin,
            "mobileMoneyHiddenFeeRate" to parsed.mobileMoneyHiddenFeeRate,
            "eventTicketOwnerFeeRate" to parsed.eventTicketOwnerFeeRate,
            "marketplacePlatinumFeeRate" to parsed.marketplacePlatinumFeeRate,
            "garageSaleFeeRate" to parsed.garageSaleFeeRate,
            "walletExternalCurrencyChangeFeeRate" to parsed.walletExternalCurrencyChangeFeeRate
        )

        viewModelScope.launch {
            _uiState.update { it.copy(isSaving = true, errorMessage = null, statusMessage = null) }
            try {
                val response = FunctionsClient.callMap("ownerSaveFeeSettings", payload)
                val message = ((response?.get("data") as? Map<*, *>)?.string("message"))
                    ?: response?.string("message")
                    ?: "Fee settings saved."
                _uiState.update {
                    it.copy(
                        isSaving = false,
                        statusMessage = message,
                        lastLoaded = it.toSnapshot()
                    )
                }
            } catch (e: Exception) {
                val message = (e as? FirebaseFunctionsException)?.message
                    ?: e.message
                    ?: "Failed to save fee settings."
                _uiState.update { it.copy(isSaving = false, errorMessage = message) }
            }
        }
    }

    private fun parseAll(): ParsedFees? {
        val s = _uiState.value
        fun d(raw: String) = raw.trim().toDoubleOrNull()
        val blind = d(s.blindDateFeeUsd) ?: return null
        val agent = d(s.agentAuthorizationFeeUsd) ?: return null
        val ad = d(s.adPostFeeUsd) ?: return null
        val forex = d(s.forexProfitMargin) ?: return null
        val stripe = d(s.stripeForexDepositProfitMargin) ?: return null
        val hidden = d(s.mobileMoneyHiddenFeeRate) ?: return null
        val event = d(s.eventTicketOwnerFeeRate) ?: return null
        val plat = d(s.marketplacePlatinumFeeRate) ?: return null
        val garage = d(s.garageSaleFeeRate) ?: return null
        val wallet = d(s.walletExternalCurrencyChangeFeeRate) ?: return null
        return ParsedFees(
            blindDateFeeUsd = blind,
            agentAuthorizationFeeUsd = agent,
            adPostFeeUsd = ad,
            forexProfitMargin = forex,
            stripeForexDepositProfitMargin = stripe,
            mobileMoneyHiddenFeeRate = hidden,
            eventTicketOwnerFeeRate = event,
            marketplacePlatinumFeeRate = plat,
            garageSaleFeeRate = garage,
            walletExternalCurrencyChangeFeeRate = wallet
        )
    }
}

private fun Double.feeString(): String = toString()

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun OwnerFeeSettingsScreen(
    onBack: () -> Unit
) {
    val viewModel: OwnerFeeSettingsViewModel = viewModel()
    val uiState by viewModel.uiState.collectAsState()
    val snackbarHostState = remember { SnackbarHostState() }

    LaunchedEffect(uiState.errorMessage) {
        uiState.errorMessage?.let {
            snackbarHostState.showSnackbar(it)
            viewModel.clearTransientMessages()
        }
    }
    LaunchedEffect(uiState.statusMessage) {
        uiState.statusMessage?.let {
            snackbarHostState.showSnackbar(it)
            viewModel.clearTransientMessages()
        }
    }

    val validation = viewModel.validationMessage()
    val gradient = Brush.verticalGradient(
        colors = listOf(
            AdminPurpleLight.copy(alpha = 0.55f),
            MaterialTheme.colorScheme.surface
        )
    )

    Scaffold(
        containerColor = Color.Transparent,
        snackbarHost = { SnackbarHost(snackbarHostState) },
        topBar = {
            TopAppBar(
                title = {
                    Column {
                        Text("Fee settings", style = MaterialTheme.typography.titleLarge, fontWeight = FontWeight.Bold)
                        Text(
                            "Platform pricing & margins",
                            style = MaterialTheme.typography.bodySmall,
                            color = MaterialTheme.colorScheme.onSurfaceVariant
                        )
                    }
                },
                navigationIcon = {
                    IconButton(onClick = onBack) {
                        Icon(Icons.AutoMirrored.Filled.ArrowBack, contentDescription = "Back")
                    }
                },
                actions = {
                    IconButton(onClick = viewModel::refresh, enabled = !uiState.isLoading) {
                        Icon(Icons.Default.Refresh, contentDescription = "Refresh")
                    }
                },
                colors = TopAppBarDefaults.topAppBarColors(containerColor = Color.Transparent)
            )
        }
    ) { innerPadding ->
        Box(
            modifier = Modifier
                .fillMaxSize()
                .background(gradient)
                .padding(innerPadding)
        ) {
            if (uiState.isLoading && uiState.lastLoaded == null) {
                Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
                    Column(horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(12.dp)) {
                        CircularProgressIndicator(color = AdminPurple)
                        Text("Loading fee configuration…", style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
                    }
                }
            } else {
                Column(
                    modifier = Modifier
                        .fillMaxSize()
                        .verticalScroll(rememberScrollState())
                        .padding(horizontal = 20.dp)
                        .padding(bottom = 28.dp),
                    verticalArrangement = Arrangement.spacedBy(16.dp)
                ) {
                    if (uiState.isLoading) {
                        LinearProgressIndicator(
                            modifier = Modifier.fillMaxWidth().clip(RoundedCornerShape(4.dp)),
                            color = AdminPurple,
                            trackColor = AdminPurple.copy(alpha = 0.15f)
                        )
                    }

                    FeeSettingsHeroCard()

                    validation?.let { msg ->
                        ValidationBanner(message = msg, isError = true)
                    }

                    FeeSectionCard(
                        title = "Fixed fees (USD)",
                        subtitle = "Charged in US dollars for the listed products and flows."
                    ) {
                        FeeOutlinedField(
                            label = "Blind date fee",
                            value = uiState.blindDateFeeUsd,
                            onValueChange = viewModel::onBlindDateFeeChange,
                            supportingText = "Per blind-date unlock or equivalent flow."
                        )
                        FeeOutlinedField(
                            label = "Agent authorization fee",
                            value = uiState.agentAuthorizationFeeUsd,
                            onValueChange = viewModel::onAgentAuthorizationFeeChange,
                            supportingText = "One-time or recurring agent verification charge."
                        )
                        FeeOutlinedField(
                            label = "Sponsored ad listing fee",
                            value = uiState.adPostFeeUsd,
                            onValueChange = viewModel::onAdPostFeeChange,
                            supportingText = "Wallet charge when publishing a sponsored ad (if enabled)."
                        )
                    }

                    FeeSectionCard(
                        title = "FX & deposits",
                        subtitle = "Decimal rates from 0 to 1 (example: 0.05 = 5%)."
                    ) {
                        FeeOutlinedField(
                            label = "Forex profit margin",
                            value = uiState.forexProfitMargin,
                            onValueChange = viewModel::onForexMarginChange,
                            supportingText = "Markup on currency conversion."
                        )
                        FeeOutlinedField(
                            label = "Stripe forex deposit margin",
                            value = uiState.stripeForexDepositProfitMargin,
                            onValueChange = viewModel::onStripeForexMarginChange,
                            supportingText = "Applied on Stripe deposit paths that touch FX."
                        )
                        FeeOutlinedField(
                            label = "Mobile money hidden fee rate",
                            value = uiState.mobileMoneyHiddenFeeRate,
                            onValueChange = viewModel::onMobileMoneyFeeChange,
                            supportingText = "Embedded margin on mobile-money rails."
                        )
                    }

                    FeeSectionCard(
                        title = "Commerce & payouts",
                        subtitle = "Owner share on tickets, marketplace, garage sales, and cross-currency payouts."
                    ) {
                        FeeOutlinedField(
                            label = "Event ticket owner fee rate",
                            value = uiState.eventTicketOwnerFeeRate,
                            onValueChange = viewModel::onEventTicketOwnerRateChange,
                            supportingText = "Platform share of paid event tickets."
                        )
                        FeeOutlinedField(
                            label = "Marketplace platinum fee rate",
                            value = uiState.marketplacePlatinumFeeRate,
                            onValueChange = viewModel::onMarketplacePlatinumRateChange,
                            supportingText = "Fee on platinum marketplace listings."
                        )
                        FeeOutlinedField(
                            label = "Garage sale fee rate",
                            value = uiState.garageSaleFeeRate,
                            onValueChange = viewModel::onGarageSaleRateChange,
                            supportingText = "Platform fee on garage-sale wallet checkouts."
                        )
                        FeeOutlinedField(
                            label = "Wallet external currency change rate",
                            value = uiState.walletExternalCurrencyChangeFeeRate,
                            onValueChange = viewModel::onWalletExternalCurrencyRateChange,
                            supportingText = "When payout currency differs from wallet currency (Connect withdrawals)."
                        )
                    }

                    FeeSectionCard(title = "Actions", subtitle = null) {
                        Button(
                            onClick = viewModel::save,
                            modifier = Modifier.fillMaxWidth(),
                            enabled = viewModel.canSave,
                            shape = RoundedCornerShape(14.dp)
                        ) {
                            if (uiState.isSaving) {
                                CircularProgressIndicator(
                                    modifier = Modifier.size(22.dp),
                                    strokeWidth = 2.dp,
                                    color = MaterialTheme.colorScheme.onPrimary
                                )
                            } else {
                                Text("Save changes", fontWeight = FontWeight.SemiBold)
                            }
                        }
                        OutlinedButton(
                            onClick = viewModel::restoreLastLoaded,
                            modifier = Modifier.fillMaxWidth(),
                            enabled = uiState.hasUnsavedChanges && !uiState.isSaving && !uiState.isLoading && uiState.lastLoaded != null,
                            shape = RoundedCornerShape(14.dp)
                        ) {
                            Text("Restore last loaded")
                        }
                        TextButton(
                            onClick = viewModel::applyDefaults,
                            modifier = Modifier.fillMaxWidth(),
                            enabled = !uiState.isSaving && !uiState.isLoading
                        ) {
                            Text("Apply recommended defaults")
                        }
                        if (uiState.hasUnsavedChanges) {
                            Text(
                                "You have unsaved changes.",
                                style = MaterialTheme.typography.labelMedium,
                                color = MaterialTheme.colorScheme.primary,
                                modifier = Modifier.padding(top = 4.dp)
                            )
                        }
                    }

                    HorizontalDivider(modifier = Modifier.padding(vertical = 4.dp), color = MaterialTheme.colorScheme.outlineVariant)
                    Text(
                        "Changes apply to new operations after save. Existing bookings and ledger entries are not retroactively adjusted.",
                        style = MaterialTheme.typography.bodySmall,
                        color = MaterialTheme.colorScheme.onSurfaceVariant
                    )
                }
            }
        }
    }
}

@Composable
private fun FeeSettingsHeroCard() {
    Card(
        modifier = Modifier.fillMaxWidth(),
        shape = RoundedCornerShape(22.dp),
        colors = CardDefaults.cardColors(containerColor = MaterialTheme.colorScheme.surface),
        elevation = CardDefaults.cardElevation(defaultElevation = 2.dp)
    ) {
        Row(
            modifier = Modifier.padding(18.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(14.dp)
        ) {
            Box(
                modifier = Modifier
                    .size(52.dp)
                    .clip(CircleShape)
                    .background(AdminPurple.copy(alpha = 0.12f)),
                contentAlignment = Alignment.Center
            ) {
                Icon(Icons.Default.Tune, contentDescription = null, tint = AdminPurple, modifier = Modifier.size(28.dp))
            }
            Column(modifier = Modifier.weight(1f)) {
                Text("Owner fee console", style = MaterialTheme.typography.titleMedium, fontWeight = FontWeight.Bold)
                Text(
                    "Tune USD fees and percentage rates in one place. Use refresh after edits elsewhere.",
                    style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant
                )
            }
        }
    }
}

@Composable
private fun FeeSectionCard(
    title: String,
    subtitle: String?,
    content: @Composable ColumnScope.() -> Unit
) {
    Card(
        modifier = Modifier.fillMaxWidth(),
        shape = RoundedCornerShape(22.dp),
        colors = CardDefaults.cardColors(containerColor = MaterialTheme.colorScheme.surface),
        elevation = CardDefaults.cardElevation(defaultElevation = 1.dp)
    ) {
        Column(
            modifier = Modifier.padding(18.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp)
        ) {
            Text(title, style = MaterialTheme.typography.titleMedium, fontWeight = FontWeight.SemiBold)
            subtitle?.let {
                Text(it, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
            }
            content()
        }
    }
}

@Composable
private fun ColumnScope.FeeOutlinedField(
    label: String,
    value: String,
    onValueChange: (String) -> Unit,
    supportingText: String
) {
    OutlinedTextField(
        value = value,
        onValueChange = onValueChange,
        modifier = Modifier.fillMaxWidth(),
        label = { Text(label) },
        supportingText = { Text(supportingText) },
        singleLine = true,
        shape = RoundedCornerShape(14.dp),
        keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Decimal)
    )
}

@Composable
private fun ValidationBanner(message: String, isError: Boolean) {
    val bg = if (isError) MaterialTheme.colorScheme.errorContainer.copy(alpha = 0.35f)
    else MaterialTheme.colorScheme.secondaryContainer.copy(alpha = 0.4f)
    val fg = if (isError) MaterialTheme.colorScheme.onErrorContainer else MaterialTheme.colorScheme.onSecondaryContainer
    Card(
        modifier = Modifier.fillMaxWidth(),
        shape = RoundedCornerShape(16.dp),
        colors = CardDefaults.cardColors(containerColor = bg)
    ) {
        Text(
            message,
            modifier = Modifier.padding(horizontal = 14.dp, vertical = 12.dp),
            style = MaterialTheme.typography.bodySmall,
            color = fg,
            fontWeight = FontWeight.Medium
        )
    }
}

private fun Map<String, Any>.number(key: String, fallback: Double): Double =
    (this[key] as? Number)?.toDouble() ?: fallback

private fun Map<*, *>.string(key: String): String? =
    (this[key] as? String)?.trim()?.takeIf { it.isNotEmpty() }
