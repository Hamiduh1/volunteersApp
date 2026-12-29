package com.example.volunteersApp.employer.ui.home

import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewModelScope
import com.google.firebase.Firebase
import com.google.firebase.auth.auth
import com.google.firebase.firestore.firestore
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch
import kotlinx.coroutines.tasks.await
import com.example.volunteersApp.firebase.FirestoreCollection
import com.example.volunteersApp.firebase.FirestoreSubcollection

data class EmployerHomeUiState(
    val welcomeMessage: String = "Employer",
    val isLoading: Boolean = false,
    val jobCount: Int = 0,
    val openJobCount: Int = 0,
    val applicationCount: Int = 0,
    val pendingApplicationCount: Int = 0,
    val approvedApplicationCount: Int = 0
)

class EmployerHomeViewModel : ViewModel() {
    private val auth = Firebase.auth
    private val db = Firebase.firestore

    private val _uiState = MutableStateFlow(EmployerHomeUiState())
    val uiState = _uiState.asStateFlow()

    init {
        refresh()
    }

    fun refresh() {
        viewModelScope.launch {
            _uiState.update { it.copy(isLoading = true) }
            val userId = auth.currentUser?.uid
            if (userId == null) {
                _uiState.update { it.copy(isLoading = false) }
                return@launch
            }
            val displayName = auth.currentUser?.displayName?.trim().orEmpty()
                .ifBlank { auth.currentUser?.email?.substringBefore("@").orEmpty() }
                .ifBlank { "Employer" }

            try {
                val jobsSnapshot = db.collection(FirestoreCollection.JOBS)
                    .whereEqualTo("employerUid", userId)
                    .get()
                    .await()
                val applicationsSnapshot = db.collection(FirestoreSubcollection.APPLICATIONS)
                    .whereEqualTo("employerUid", userId)
                    .get()
                    .await()
                val openJobs = jobsSnapshot.documents.count { doc ->
                    val deleted = doc.getBoolean("isDeleted") == true
                    val inactive = doc.getBoolean("isActive") == false
                    val status = doc.getString("status")?.trim()?.lowercase().orEmpty().ifBlank { "open" }
                    !deleted && !inactive && status != "closed"
                }
                val pending = applicationsSnapshot.documents.count { doc ->
                    val status = doc.getString("status")?.trim()?.uppercase().orEmpty()
                    status in setOf("PENDING", "VIEWED", "WAITLISTED", "")
                }
                val approved = applicationsSnapshot.documents.count { doc ->
                    val status = doc.getString("status")?.trim()?.uppercase().orEmpty()
                    status in setOf("APPROVED", "ACCEPTED", "ATTENDED", "COMPLETED")
                }

                _uiState.update {
                    it.copy(
                        welcomeMessage = displayName,
                        jobCount = jobsSnapshot.size(),
                        openJobCount = openJobs,
                        applicationCount = applicationsSnapshot.size(),
                        pendingApplicationCount = pending,
                        approvedApplicationCount = approved,
                        isLoading = false
                    )
                }
            } catch (e: Exception) {
                _uiState.update { it.copy(isLoading = false) } // Handle error appropriately
            }
        }
    }
}
