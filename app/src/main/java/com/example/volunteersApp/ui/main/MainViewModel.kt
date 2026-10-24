package com.example.volunteersApp.ui.main

import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewModelScope
import com.example.volunteersApp.push.PushTokenRegistrar
import com.example.volunteersApp.session.DeviceSessionIdentity
import com.example.volunteersApp.session.DeviceSessionService
import com.google.firebase.Firebase
import com.google.firebase.auth.auth
import com.google.firebase.firestore.firestore
import kotlinx.coroutines.launch
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.update
import java.util.Locale

/**
 * Data state for the main user profile information and app state.
 */
data class UserUiState(
    val username: String = "User",
    val email: String = "",
    val profileUrl: String? = null,
    val role: String? = null,
    val isLoggedIn: Boolean = false,
    val isLoading: Boolean = true
)

class MainViewModel : ViewModel() {
    private val auth = Firebase.auth
    private val db = Firebase.firestore

    private val _uiState = MutableStateFlow(
        auth.currentUser?.let { 
            UserUiState(isLoggedIn = true, isLoading = true)
        } ?: UserUiState(isLoggedIn = false, isLoading = false)
    )
    val uiState = _uiState.asStateFlow()

    init {
        listenToUserData()
        refreshFcmToken()
    }

    private fun listenToUserData() {
        val uid = auth.currentUser?.uid ?: run {
            _uiState.update { it.copy(isLoggedIn = false, isLoading = false) }
            return
        }

        db.collection("users").document(uid).addSnapshotListener { snapshot, error ->
            if (error != null) {
                _uiState.update { it.copy(isLoading = false) }
                return@addSnapshotListener
            }

            if (snapshot != null && snapshot.exists()) {
                val activeDeviceId = snapshot.getString("activeDeviceId")?.trim().orEmpty()
                if (activeDeviceId.isNotEmpty() && activeDeviceId != DeviceSessionIdentity.value) {
                    auth.signOut()
                    _uiState.update { it.copy(isLoggedIn = false, isLoading = false) }
                    return@addSnapshotListener
                }
                val normalizedRole = sequenceOf(
                    snapshot.getString("role"),
                    snapshot.getString("userRole"),
                    snapshot.getString("userType"),
                    snapshot.getString("accountType"),
                    snapshot.getString("profileType")
                )
                    .mapNotNull { it?.trim()?.lowercase(Locale.ROOT)?.takeIf(String::isNotBlank) }
                    .firstOrNull()
                _uiState.update {
                    it.copy(
                        username = snapshot.getString("username") ?: snapshot.getString("name") ?: "User",
                        email = snapshot.getString("email") ?: auth.currentUser?.email ?: "",
                        profileUrl = snapshot.getString("profilePictureUrl")
                            ?: snapshot.getString("profileImageUrl"),
                        role = normalizedRole,
                        isLoggedIn = true,
                        isLoading = false
                    )
                }
            } else {
                _uiState.update { it.copy(isLoading = false) }
            }
        }
    }

    private fun refreshFcmToken() {
        if (auth.currentUser == null) return
        viewModelScope.launch {
            // User profile writes cannot modify sensitive routing fields. The callable stores
            // the token in `user_private/{uid}`, where call notification functions read it.
            runCatching { PushTokenRegistrar.publishCurrentToken() }
        }
    }

    fun signOut() {
        viewModelScope.launch {
            // Do this while Auth/App Check are still valid so the next account on a shared
            // device cannot receive the previous account's incoming calls.
            runCatching { PushTokenRegistrar.clearBeforeSignOut() }
            DeviceSessionService.release()
            auth.signOut()
            _uiState.update { it.copy(isLoggedIn = false, isLoading = false) }
        }
    }
}
