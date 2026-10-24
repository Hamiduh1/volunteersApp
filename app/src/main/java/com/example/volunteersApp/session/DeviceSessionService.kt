package com.example.volunteersApp.session

import com.example.volunteersApp.firebase.FunctionsClient

object DeviceSessionService {
    suspend fun claim(replaceExisting: Boolean): Boolean {
        val response = FunctionsClient.callMap(
            "claimActiveDeviceSession",
            mapOf(
                "deviceId" to DeviceSessionIdentity.value,
                "platform" to "android",
                "replaceExisting" to replaceExisting
            )
        )
        return response?.get("requiresConfirmation") == true
    }

    suspend fun release() {
        runCatching {
            FunctionsClient.callMap(
                "releaseActiveDeviceSession",
                mapOf("deviceId" to DeviceSessionIdentity.value)
            )
        }
    }
}
