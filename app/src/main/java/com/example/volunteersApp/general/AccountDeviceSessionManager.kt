package com.example.volunteersApp.general

import android.content.Context
import android.util.Log
import com.example.volunteersApp.firebase.CallableFunction
import com.example.volunteersApp.firebase.FirestoreCollection
import com.example.volunteersApp.firebase.FunctionsClient
import com.google.firebase.Firebase
import com.google.firebase.auth.auth
import com.google.firebase.firestore.ListenerRegistration
import com.google.firebase.firestore.Source
import com.google.firebase.firestore.firestore
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.launch
import kotlinx.coroutines.tasks.await
import java.util.UUID

/** Maintains the one-active-phone lease for the currently signed-in account. */
object AccountDeviceSessionManager {
    private const val TAG = "AccountDeviceSession"
    private const val PREFERENCES_NAME = "account_device_session"
    private const val DEVICE_ID_KEY = "installation_device_id"
    private const val SECURITY_COLLECTION = "account_security"
    private const val ACTIVE_DEVICE_DOCUMENT = "active_device"

    private val appScope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
    private var appContext: Context? = null
    private var watchedUserId: String? = null
    private var deviceListener: ListenerRegistration? = null
    private var userListener: ListenerRegistration? = null

    fun install(context: Context) {
        appContext = context.applicationContext
        Firebase.auth.addAuthStateListener { auth ->
            if (auth.currentUser == null) stopWatching()
        }
    }

    /** Stable id for this app installation. Used by login lease and push registration. */
    fun currentInstallationId(): String = installationId()

    /** Claims this app installation after an interactive sign-in. */
    suspend fun claimCurrentDeviceSession() {
        val userId = Firebase.auth.currentUser?.uid?.trim()
            ?: throw IllegalStateException("You must be signed in to secure this device.")
        FunctionsClient.callMap(
            CallableFunction.CLAIM_ACCOUNT_DEVICE_SESSION,
            mapOf(
                "deviceId" to installationId(),
                "platform" to "android",
            ),
        ) ?: throw IllegalStateException("The account security service returned no response.")
        watchActiveDevice(userId)
    }

    /**
     * Verifies an existing login without silently taking over another phone.
     * A missing lease is claimed once so accounts created before this rollout migrate safely.
     */
    suspend fun ensureCurrentDeviceSession(): Boolean {
        val userId = Firebase.auth.currentUser?.uid?.trim() ?: return false
        val userRef = Firebase.firestore
            .collection(FirestoreCollection.USERS)
            .document(userId)
        val leaseDevice = userRef
            .collection(SECURITY_COLLECTION)
            .document(ACTIVE_DEVICE_DOCUMENT)
            .get(Source.SERVER)
            .await()
            .getString("deviceId")
            .orEmpty()
            .trim()
        val routingDevice = userRef
            .get(Source.SERVER)
            .await()
            .getString("activeDeviceId")
            .orEmpty()
            .trim()

        if (isOwnedByAnotherPhone(leaseDevice) || isOwnedByAnotherPhone(routingDevice)) {
            Log.w(TAG, "Ending a replaced device session for uid=$userId")
            Firebase.auth.signOut()
            stopWatching()
            return false
        }
        val ownsLease = leaseDevice == installationId()
        val ownsRouting = routingDevice == installationId()
        if ((!ownsLease && !ownsRouting) || (ownsLease && routingDevice.isBlank()) || (ownsRouting && leaseDevice.isBlank())) {
            claimCurrentDeviceSession()
            return true
        }
        watchActiveDevice(userId)
        return true
    }

    /** Starts lease watchers after a transient ensure failure so a later takeover can still sign out. */
    fun watchCurrentDeviceSession() {
        val userId = Firebase.auth.currentUser?.uid?.trim().orEmpty()
        if (userId.isBlank()) return
        watchActiveDevice(userId)
    }

    /** Clears this phone's lease on voluntary logout so another phone can become active. */
    suspend fun releaseCurrentDeviceSession() {
        if (Firebase.auth.currentUser?.uid.isNullOrBlank()) {
            stopWatching()
            return
        }
        runCatching {
            FunctionsClient.callMap(
                CallableFunction.RELEASE_ACCOUNT_DEVICE_SESSION,
                mapOf("deviceId" to installationId()),
            )
        }.onFailure { error ->
            Log.w(TAG, "Unable to release account device session", error)
        }
        stopWatching()
    }

    /**
     * Releases the lease then signs out. Uses an app-scoped job so Activity finish
     * cannot cancel the callable before Auth is cleared.
     */
    fun releaseAndSignOutAsync() {
        appScope.launch {
            runCatching { releaseCurrentDeviceSession() }
            runCatching { Firebase.auth.signOut() }
                .onFailure { error -> Log.w(TAG, "Sign-out after lease release failed", error) }
        }
    }

    private fun watchActiveDevice(userId: String) {
        if (watchedUserId == userId && deviceListener != null && userListener != null) return
        stopWatching()
        watchedUserId = userId
        val userRef = Firebase.firestore
            .collection(FirestoreCollection.USERS)
            .document(userId)
        deviceListener = userRef
            .collection(SECURITY_COLLECTION)
            .document(ACTIVE_DEVICE_DOCUMENT)
            .addSnapshotListener { snapshot, error ->
                if (error != null) {
                    Log.w(TAG, "Unable to observe account device session", error)
                    return@addSnapshotListener
                }
                // A cached lease may belong to a phone that was just replaced by this sign-in.
                if (snapshot?.metadata?.isFromCache == true) return@addSnapshotListener
                signOutIfReplaced(snapshot?.getString("deviceId"))
            }
        userListener = userRef.addSnapshotListener { snapshot, error ->
            if (error != null) {
                Log.w(TAG, "Unable to observe active device routing", error)
                return@addSnapshotListener
            }
            if (snapshot?.metadata?.isFromCache == true) return@addSnapshotListener
            signOutIfReplaced(snapshot?.getString("activeDeviceId"))
        }
    }

    private fun signOutIfReplaced(activeDevice: String?) {
        if (!isOwnedByAnotherPhone(activeDevice)) return
        Log.w(TAG, "Account became active on another device; signing out.")
        Firebase.auth.signOut()
        stopWatching()
    }

    private fun isOwnedByAnotherPhone(activeDevice: String?): Boolean {
        val clean = activeDevice?.trim().orEmpty()
        return clean.isNotBlank() && clean != installationId()
    }

    private fun stopWatching() {
        deviceListener?.remove()
        userListener?.remove()
        deviceListener = null
        userListener = null
        watchedUserId = null
    }

    private fun installationId(): String {
        val context = appContext
            ?: throw IllegalStateException("Account device security has not been initialized.")
        val preferences = context.getSharedPreferences(PREFERENCES_NAME, Context.MODE_PRIVATE)
        val existing = preferences.getString(DEVICE_ID_KEY, null)?.trim()
        if (!existing.isNullOrBlank()) return existing
        val generated = UUID.randomUUID().toString()
        preferences.edit().putString(DEVICE_ID_KEY, generated).apply()
        return generated
    }
}
