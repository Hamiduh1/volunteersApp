package com.example.volunteersApp.firebase

import com.google.firebase.Firebase
import com.google.firebase.functions.functions
import kotlinx.coroutines.tasks.await

object FunctionsClient {
    @Suppress("UNCHECKED_CAST")
    suspend fun callMap(
        name: String,
        data: Map<String, Any?> = emptyMap()
    ): Map<String, Any?>? {
        val payload = data.takeIf { it.isNotEmpty() }
        val result = Firebase.functions
            .getHttpsCallable(name)
            .call(payload)
            .await()
        return result.data as? Map<String, Any?>
    }
}
