package com.example.volunteersApp.jobs

import android.util.Log
import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewModelScope
import com.example.volunteersApp.models.Job
import com.google.firebase.Firebase
import com.google.firebase.auth.auth
import com.google.firebase.firestore.FieldValue
import com.google.firebase.firestore.ListenerRegistration
import com.google.firebase.firestore.firestore
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch
import kotlinx.coroutines.tasks.await
import java.util.Date
import com.example.volunteersApp.firebase.FirestoreCollection
import com.example.volunteersApp.firebase.FirestoreSubcollection
import com.example.volunteersApp.firebase.CallableFunction
import com.example.volunteersApp.firebase.FunctionsClient

data class JobDetailUiState(
    val job: Job? = null,
    val isLoading: Boolean = false,
    val error: String? = null,
    val applicationStatus: JobDetailViewModel.ApplicationStatus = JobDetailViewModel.ApplicationStatus.UNKNOWN
)

class JobDetailViewModel : ViewModel() {

    private val db = Firebase.firestore
    private val auth = Firebase.auth
    private val TAG = "JobDetailViewModel"

    private val _uiState = MutableStateFlow(JobDetailUiState())
    val uiState: StateFlow<JobDetailUiState> = _uiState.asStateFlow()

    private var jobListener: ListenerRegistration? = null
    private var applicationListener: ListenerRegistration? = null

    enum class ApplicationStatus { UNKNOWN, APPLIED_PENDING, APPROVED, REJECTED, CAN_APPLY, JOB_CLOSED, JOB_FULL }

    fun loadJobDetails(jobId: String) {
        if (jobId.isEmpty()) {
            _uiState.update { it.copy(error = "Invalid Job ID") }
            return
        }

        jobListener?.remove()
        applicationListener?.remove()
        _uiState.update { it.copy(isLoading = true, error = null) }

        jobListener = db.collection(FirestoreCollection.JOBS).document(jobId)
            .addSnapshotListener { snapshot, error ->
                if (error != null) {
                    _uiState.update { it.copy(isLoading = false, error = error.localizedMessage) }
                    return@addSnapshotListener
                }

                if (snapshot != null && snapshot.exists()) {
                    val fetchedJob = snapshot.toJobDetailOrNull()
                    _uiState.update { it.copy(job = fetchedJob, isLoading = false) }

                    listenForApplicationStatus(jobId, snapshot)
                } else {
                    _uiState.update { it.copy(isLoading = false, error = "Job not found") }
                }
            }
    }

    private fun listingStatus(jobSnapshot: com.google.firebase.firestore.DocumentSnapshot): ApplicationStatus {
        val deleted = jobSnapshot.getBoolean("isDeleted") == true || jobSnapshot.getBoolean("deleted") == true
        val inactive = jobSnapshot.getBoolean("isActive") == false
        val closedEntries = jobSnapshot.getBoolean("closeEntries") == true ||
            jobSnapshot.getBoolean("retainedForHistory") == true
        val status = jobSnapshot.getString("status")?.trim()?.uppercase().orEmpty()
        val closedStatus = status in setOf("CLOSED", "COMPLETED", "CANCELLED", "ARCHIVED")
        val deadline = jobSnapshot.getTimestamp("applicationDeadline")
            ?: jobSnapshot.getTimestamp("eventDateTime")
        val deadlinePassed = deadline?.toDate()?.before(Date()) == true
        if (deleted || inactive || closedEntries || closedStatus || deadlinePassed) {
            return ApplicationStatus.JOB_CLOSED
        }
        val needed = jobSnapshot.intField("volunteersNeeded", "totalSlots") ?: 0
        val filled = jobSnapshot.intField("slotsFilled", "applicantsCount") ?: 0
        if (needed > 0 && filled >= needed) return ApplicationStatus.JOB_FULL
        return ApplicationStatus.CAN_APPLY
    }

    private fun com.google.firebase.firestore.DocumentSnapshot.intField(vararg keys: String): Int? {
        for (key in keys) {
            when (val value = get(key)) {
                is Number -> return value.toInt()
                is String -> value.trim().toIntOrNull()?.let { return it }
            }
        }
        return null
    }

    private fun com.google.firebase.firestore.DocumentSnapshot.toJobDetailOrNull(): Job? {
        if (!exists()) return null
        val mapped = try {
            toObject(Job::class.java)
        } catch (_: Exception) {
            null
        } ?: Job(jobId = id)
        val needed = intField("volunteersNeeded", "totalSlots") ?: mapped.volunteersNeeded
        val filled = intField("slotsFilled", "applicantsCount") ?: mapped.slotsFilled
        return mapped.copy(
            jobId = id.ifBlank { mapped.jobId },
            title = getString("title") ?: getString("jobTitle") ?: mapped.title,
            employerName = getString("organizationName") ?: getString("employerName") ?: mapped.employerName,
            description = getString("description") ?: mapped.description,
            locationString = getString("locationName") ?: getString("locationString")
                ?: getString("location") ?: mapped.locationString,
            category = getString("category") ?: getString("jobType") ?: mapped.category,
            volunteersNeeded = needed,
            totalSlots = if (needed > 0) needed else mapped.totalSlots,
            slotsFilled = filled,
            applicantsCount = intField("applicantsCount") ?: mapped.applicantsCount,
            applicationDeadline = getTimestamp("applicationDeadline")
                ?: getTimestamp("eventDateTime")
                ?: mapped.applicationDeadline,
        )
    }

    private fun listenForApplicationStatus(
        jobId: String,
        jobSnapshot: com.google.firebase.firestore.DocumentSnapshot
    ) {
        val openStatus = listingStatus(jobSnapshot)
        val currentUser = auth.currentUser
        if (currentUser == null) {
            _uiState.update { it.copy(applicationStatus = openStatus) }
            return
        }

        applicationListener = db.collection(FirestoreSubcollection.APPLICATIONS)
            .whereEqualTo("jobId", jobId)
            .whereEqualTo("userId", currentUser.uid)
            .addSnapshotListener { snapshot, error ->
                if (error != null) {
                    _uiState.update { it.copy(error = "Status check failed") }
                    return@addSnapshotListener
                }

                val status = if (snapshot != null && !snapshot.isEmpty) {
                    val newestDoc = snapshot.documents.maxByOrNull { doc ->
                        doc.getTimestamp("lastUpdatedAt")?.toDate()?.time
                            ?: doc.getTimestamp("appliedAt")?.toDate()?.time
                            ?: doc.getTimestamp("appliedDate")?.toDate()?.time
                            ?: 0L
                    }
                    parseApplicationStatus(newestDoc?.getString("status"), openStatus)
                } else {
                    // Legacy fallback for old records stored only under jobs/{jobId}/applications/{uid}.
                    viewModelScope.launch {
                        val legacyStatus = resolveLegacySubcollectionStatus(jobId, currentUser.uid, openStatus)
                        _uiState.update { state ->
                            state.copy(applicationStatus = legacyStatus ?: openStatus)
                        }
                    }
                    null
                }

                if (status != null) {
                    _uiState.update { it.copy(applicationStatus = status) }
                }
            }
    }

    private suspend fun resolveLegacySubcollectionStatus(
        jobId: String,
        userId: String,
        openStatus: ApplicationStatus
    ): ApplicationStatus? {
        return try {
            val legacyDoc = db.collection(FirestoreCollection.JOBS).document(jobId)
                .collection(FirestoreSubcollection.APPLICATIONS).document(userId)
                .get()
                .await()
            if (legacyDoc.exists()) parseApplicationStatus(legacyDoc.getString("status"), openStatus) else null
        } catch (e: Exception) {
            null
        }
    }

    private fun parseApplicationStatus(
        rawStatus: String?,
        openStatus: ApplicationStatus
    ): ApplicationStatus {
        return when (rawStatus?.trim()?.lowercase()) {
            "pending", "viewed", "waitlisted" -> ApplicationStatus.APPLIED_PENDING
            "approved", "accepted", "attended", "completed" -> ApplicationStatus.APPROVED
            "rejected", "rejected_by_employer" -> ApplicationStatus.REJECTED
            "withdrawn" -> openStatus
            else -> ApplicationStatus.UNKNOWN
        }
    }

    fun applyForJob(job: Job) {
        if (auth.currentUser == null) {
            _uiState.update { it.copy(error = "Please sign in before applying.") }
            return
        }
        viewModelScope.launch {
            _uiState.update { it.copy(isLoading = true) }
            try {
                val normalizedJobId = job.jobId.trim()
                if (normalizedJobId.isBlank()) {
                    throw IllegalStateException("This opportunity is unavailable.")
                }
                val result = FunctionsClient.callMap(
                    CallableFunction.APPLY_FOR_JOB,
                    mapOf("jobId" to normalizedJobId)
                )
                if (result?.get("success") != true) {
                    throw IllegalStateException("Could not submit your application. Please try again.")
                }
                _uiState.update { it.copy(applicationStatus = ApplicationStatus.APPLIED_PENDING) }
            } catch (e: Exception) {
                Log.e(TAG, "Apply failed", e)
                _uiState.update { it.copy(error = e.message ?: "Could not submit application.") }
            } finally {
                _uiState.update { it.copy(isLoading = false) }
            }
        }
    }

    override fun onCleared() {
        super.onCleared()
        jobListener?.remove()
        applicationListener?.remove()
    }
}
