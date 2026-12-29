package com.example.volunteersApp.employer.ui.main

import androidx.lifecycle.ViewModel
import com.example.volunteersApp.ui.main.MirroredNavigationCatalog
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.asStateFlow

/**
 * ViewModel for the Employer Main shell.
 * Handles the high-level UI state for the navigation drawer and general employer-side events.
 */
class EmployerMainViewModel : ViewModel() {
    private val _currentTitle = MutableStateFlow("Employer Hub")
    val currentTitle = _currentTitle.asStateFlow()

    fun updateTitle(route: String?) {
        _currentTitle.value = getTitleForRoute(route)
    }

    private fun getTitleForRoute(route: String?): String {
        MirroredNavigationCatalog.titleForRoute(route)?.let { return it }
        return when {
            route == "home" -> "Employer Hub"
            route == "jobs" -> "Posted Opportunities"
            route?.startsWith("edit_job") == true -> "Edit Opportunity"
            route == "applications" -> "Requests"
            route?.startsWith("applications/") == true -> "Requests"
            route == "profile" -> "Organization Profile"
            route == "wallet" -> "Global Wallet"
            route == "payments" -> "Payment Methods"
            route == "live" -> "Live Streams"
            route == "ai_assistant" -> "AI Assistant"
            route == "post_job" -> "Post a New Job"
            else -> "Employer Hub"
        }
    }
}
