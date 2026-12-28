package com.example.volunteersApp.notifications

import android.util.Log
import com.example.volunteersApp.firebase.CallableFunction
import com.example.volunteersApp.firebase.FunctionsClient
import com.example.volunteersApp.general.AccountDeviceSessionManager
import com.google.firebase.Firebase
import com.google.firebase.auth.auth
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.launch

/**
 * Registers the device FCM token via the shared `registerUserPushTokens` callable.
 * Token writes stay on the server so a replaced phone cannot restore push routing.
 */
object PushTokenRegistrar {
    private const val TAG = "PushTokenRegistrar"
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)

    fun registerAsync(token: String) {
        val cleanToken = token.trim()
        if (cleanToken.isBlank()) return
        scope.launch {
            register(cleanToken)
        }
    }

    suspend fun register(token: String) {
        val cleanToken = token.trim()
        if (cleanToken.isBlank()) return

        val uid = Firebase.auth.currentUser?.uid?.trim().orEmpty()
        if (uid.isBlank()) return

        runCatching {
            registerViaCallable(cleanToken)
        }.onFailure { error ->
            Log.w(TAG, "registerUserPushTokens failed", error)
        }
    }

    private suspend fun registerViaCallable(token: String) {
        val deviceId = AccountDeviceSessionManager.currentInstallationId().trim()
        if (deviceId.isBlank()) {
            Log.w(TAG, "Skipping push registration because this phone has no device session id")
            return
        }
        val result = FunctionsClient.callData(
            CallableFunction.REGISTER_USER_PUSH_TOKENS,
            mapOf(
                "fcmToken" to token,
                "platform" to "android",
                "deviceId" to deviceId,
            ),
        )
        if (callableReportsAnotherPhone(result)) {
            Log.w(TAG, "Push registration refused because another phone is active")
            Firebase.auth.signOut()
        }
    }

    private fun callableReportsAnotherPhone(result: Any?): Boolean {
        val payload = result as? Map<*, *> ?: return false
        return payload["activeOnAnotherPhone"] == true || payload["ok"] == false
    }
}
