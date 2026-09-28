package com.example.volunteersApp.push

import com.example.volunteersApp.calls.IncomingCallPayload
import com.google.firebase.messaging.FirebaseMessagingService
import com.google.firebase.messaging.RemoteMessage
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.launch

/** Receives data-only call wake messages; Android notification payloads must not be used here. */
class IncomingCallFirebaseMessagingService : FirebaseMessagingService() {
    override fun onNewToken(token: String) {
        super.onNewToken(token)
        CoroutineScope(SupervisorJob() + Dispatchers.IO).launch {
            runCatching { PushTokenRegistrar.publish(token) }
        }
    }

    override fun onMessageReceived(message: RemoteMessage) {
        super.onMessageReceived(message)
        when (message.data["type"]?.trim()?.lowercase()) {
            "incoming_call" -> {
                IncomingCallPayload.fromRemoteData(message.data)?.let { call ->
                    IncomingCallNotifications.show(applicationContext, call)
                }
            }
            "call_cancelled", "call_ended", "call_declined", "call_missed" -> {
                val callId = message.data["callId"]?.trim()
                    ?: message.data["sessionId"]?.trim()
                    ?: return
                IncomingCallNotifications.dismiss(applicationContext, callId)
            }
        }
    }
}
