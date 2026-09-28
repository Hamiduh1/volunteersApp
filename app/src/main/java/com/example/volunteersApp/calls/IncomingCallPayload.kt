package com.example.volunteersApp.calls

import android.content.Intent
import com.google.firebase.Firebase
import com.google.firebase.auth.auth

/** Shared FCM/Firestore call contract used by iOS and Android. */
data class IncomingCallPayload(
    val receiverId: String,
    val callerId: String,
    val chatId: String,
    val callId: String,
    val callerName: String,
    val callType: String,
    val agoraChannelName: String
) {
    val isVideo: Boolean
        get() = callType == "video"

    fun isForSignedInRecipient(): Boolean {
        val currentUid = Firebase.auth.currentUser?.uid?.trim().orEmpty()
        return currentUid.isNotEmpty() && currentUid == receiverId && currentUid != callerId
    }

    fun putInto(intent: Intent): Intent = intent.apply {
        putExtra(EXTRA_RECEIVER_ID, receiverId)
        putExtra(EXTRA_CALLER_ID, callerId)
        putExtra(EXTRA_CHAT_ID, chatId)
        putExtra(EXTRA_CALL_ID, callId)
        putExtra(EXTRA_CALLER_NAME, callerName)
        putExtra(EXTRA_CALL_TYPE, callType)
        putExtra(EXTRA_AGORA_CHANNEL_NAME, agoraChannelName)
    }

    companion object {
        const val EXTRA_RECEIVER_ID = "receiverId"
        const val EXTRA_CALLER_ID = "callerId"
        const val EXTRA_CHAT_ID = "chatId"
        const val EXTRA_CALL_ID = "callId"
        const val EXTRA_CALLER_NAME = "callerName"
        const val EXTRA_CALL_TYPE = "callType"
        const val EXTRA_AGORA_CHANNEL_NAME = "agoraChannelName"

        fun fromRemoteData(data: Map<String, String>): IncomingCallPayload? {
            val type = data["type"].clean().lowercase()
            if (type != "incoming_call") return null

            val receiverId = data[EXTRA_RECEIVER_ID].clean()
            val callerId = data[EXTRA_CALLER_ID].clean()
            val chatId = data[EXTRA_CHAT_ID].clean()
            val callId = (data[EXTRA_CALL_ID] ?: data["sessionId"] ?: data["callSessionId"]).clean()
            val channelName = (data[EXTRA_AGORA_CHANNEL_NAME] ?: data["channelName"]).clean()
            if (receiverId.isEmpty() || callerId.isEmpty() || chatId.isEmpty() || callId.isEmpty() || channelName.isEmpty()) {
                return null
            }

            return IncomingCallPayload(
                receiverId = receiverId,
                callerId = callerId,
                chatId = chatId,
                callId = callId,
                callerName = data[EXTRA_CALLER_NAME].clean().ifEmpty { "Incoming call" },
                callType = if (data[EXTRA_CALL_TYPE].clean().lowercase() == "video") "video" else "audio",
                agoraChannelName = channelName
            )
        }

        fun fromIntent(intent: Intent): IncomingCallPayload? = fromRemoteData(
            mapOf(
                "type" to "incoming_call",
                EXTRA_RECEIVER_ID to intent.getStringExtra(EXTRA_RECEIVER_ID).orEmpty(),
                EXTRA_CALLER_ID to intent.getStringExtra(EXTRA_CALLER_ID).orEmpty(),
                EXTRA_CHAT_ID to intent.getStringExtra(EXTRA_CHAT_ID).orEmpty(),
                EXTRA_CALL_ID to intent.getStringExtra(EXTRA_CALL_ID).orEmpty(),
                EXTRA_CALLER_NAME to intent.getStringExtra(EXTRA_CALLER_NAME).orEmpty(),
                EXTRA_CALL_TYPE to intent.getStringExtra(EXTRA_CALL_TYPE).orEmpty(),
                EXTRA_AGORA_CHANNEL_NAME to intent.getStringExtra(EXTRA_AGORA_CHANNEL_NAME).orEmpty()
            )
        )

        private fun String?.clean(): String = this?.trim().orEmpty()
    }
}
