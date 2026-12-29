package com.example.volunteersApp.organizer

import com.example.volunteersApp.firebase.CallableFunction
import com.example.volunteersApp.firebase.FunctionsClient

suspend fun paidEventSellerSetupMessage(action: String): String? {
    return try {
        val raw = FunctionsClient.callMap(CallableFunction.GET_CONNECT_ACCOUNT_STATUS)
        val nested = raw?.get("data") as? Map<*, *>
        val status = nested ?: raw
        val ready = status.bool("hasAccount", "hasStripeAccount", "accountExists") &&
            status.bool("detailsSubmitted", "isDetailsSubmitted") &&
            status.bool("chargesEnabled", "isChargesEnabled") &&
            status.bool("payoutsEnabled", "isPayoutsEnabled")
        if (ready) {
            null
        } else {
            "Finish Stripe seller setup in Wallet > Payment Methods (Seller earnings) before you $action. Mobile money receive routes do not pay event ticket earnings."
        }
    } catch (_: Exception) {
        "We couldn't verify Stripe seller setup right now. Open Wallet > Payment Methods and finish Seller earnings before you $action."
    }
}

private fun Map<*, *>?.bool(vararg keys: String): Boolean {
    if (this == null) return false
    keys.forEach { key ->
        when (val value = this[key]) {
            is Boolean -> return value
            is String -> value.trim().lowercase().toBooleanStrictOrNull()?.let { return it }
        }
    }
    return false
}
