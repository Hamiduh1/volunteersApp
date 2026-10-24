package com.example.volunteersApp.push

import com.example.volunteersApp.firebase.FunctionsClient
import com.example.volunteersApp.session.DeviceSessionIdentity
import com.google.firebase.Firebase
import com.google.firebase.auth.auth
import com.google.firebase.messaging.FirebaseMessaging
import kotlinx.coroutines.tasks.await

/** Saves Android routing tokens through the server-only private-user path. */
object PushTokenRegistrar {
    suspend fun publishCurrentToken() {
        if (Firebase.auth.currentUser == null) return
        publish(FirebaseMessaging.getInstance().token.await())
    }

    suspend fun publish(rawToken: String) {
        if (Firebase.auth.currentUser == null) return
        val token = rawToken.trim()
        if (token.isEmpty()) return
        FunctionsClient.callMap(
            "registerUserPushTokens",
            mapOf(
                "fcmToken" to token,
                "deviceId" to DeviceSessionIdentity.value,
                "platform" to "android"
            )
        )
    }

    suspend fun clearBeforeSignOut() {
        if (Firebase.auth.currentUser == null) return
        FunctionsClient.callMap(
            "registerUserPushTokens",
            mapOf(
                "fcmToken" to "",
                "deviceId" to DeviceSessionIdentity.value,
                "platform" to "android"
            )
        )
    }
}
