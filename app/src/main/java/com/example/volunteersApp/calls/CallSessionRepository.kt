package com.example.volunteersApp.calls

import com.example.volunteersApp.firebase.FunctionsClient
import com.google.firebase.Firebase
import com.google.firebase.auth.auth
import com.google.firebase.firestore.DocumentSnapshot
import com.google.firebase.firestore.FieldValue
import com.google.firebase.firestore.ListenerRegistration
import com.google.firebase.firestore.firestore
import kotlinx.coroutines.tasks.await
import kotlin.math.abs

data class AgoraCallCredentials(
    val token: String,
    val appId: String,
    val uid: Int
)

/**
 * Performs only the call-session updates allowed by Firestore rules. Provider credentials and
 * Agora tokens remain server-authoritative through Cloud Functions.
 */
object CallSessionRepository {
    private const val CALL_SESSIONS = "call_sessions"
    private val terminalStates = setOf("ended", "declined", "missed", "cancelled", "canceled")

    suspend fun acceptIncomingCall(call: IncomingCallPayload): Boolean {
        val uid = Firebase.auth.currentUser?.uid?.trim().orEmpty()
        // Group calls have one canonical `receiverId`, while every invited
        // member must be able to answer through the shared session.
        if (uid.isEmpty() || uid == call.callerId) return false

        val ref = Firebase.firestore.collection(CALL_SESSIONS).document(call.callId)
        val session = ref.get().await()
        if (!session.isRingingFor(call, uid)) return false

        val update = mutableMapOf<String, Any>(
            "acceptedParticipantIds" to FieldValue.arrayUnion(uid),
            "updatedAt" to FieldValue.serverTimestamp()
        )
        if (!session.isGroupCall()) {
            update["status"] = "accepted"
            update["answeredAt"] = FieldValue.serverTimestamp()
        }
        ref.update(update).await()
        return true
    }

    /**
     * Records that this phone has actually presented the incoming-call UI. The caller uses this
     * receipt for the transition from "Calling" to "Ringing"; a successful FCM send alone is
     * not enough to make that claim.
     */
    suspend fun markIncomingCallRinging(call: IncomingCallPayload): Boolean {
        val uid = Firebase.auth.currentUser?.uid?.trim().orEmpty()
        if (uid.isEmpty() || uid == call.callerId) return false

        val ref = Firebase.firestore.collection(CALL_SESSIONS).document(call.callId)
        val session = ref.get().await()
        if (!session.isRingingFor(call, uid)) return false

        ref.update(
            mapOf(
                "ringingParticipantIds" to FieldValue.arrayUnion(uid),
                "ringingAt" to FieldValue.serverTimestamp(),
                "updatedAt" to FieldValue.serverTimestamp()
            )
        ).await()
        return true
    }

    suspend fun declineIncomingCall(call: IncomingCallPayload): Boolean {
        val uid = Firebase.auth.currentUser?.uid?.trim().orEmpty()
        if (uid.isEmpty() || uid == call.callerId) return false

        val ref = Firebase.firestore.collection(CALL_SESSIONS).document(call.callId)
        val session = ref.get().await()
        if (!session.isRingingFor(call, uid)) return false

        val update = mutableMapOf<String, Any>(
            "declinedParticipantIds" to FieldValue.arrayUnion(uid),
            "updatedAt" to FieldValue.serverTimestamp()
        )
        if (!session.isGroupCall()) {
            update["status"] = "declined"
            update["endedAt"] = FieldValue.serverTimestamp()
        }
        ref.update(update).await()
        return true
    }

    suspend fun endAcceptedCall(call: IncomingCallPayload) {
        val uid = Firebase.auth.currentUser?.uid?.trim().orEmpty()
        if (uid.isEmpty()) return

        val ref = Firebase.firestore.collection(CALL_SESSIONS).document(call.callId)
        val session = ref.get().await()
        if (!session.exists()) return

        val update = mutableMapOf<String, Any>(
            "endedParticipantIds" to FieldValue.arrayUnion(uid),
            "updatedAt" to FieldValue.serverTimestamp()
        )
        if (!session.isGroupCall()) {
            update["status"] = "ended"
            update["endedAt"] = FieldValue.serverTimestamp()
        }
        ref.update(update).await()
    }

    suspend fun requestAgoraCredentials(call: IncomingCallPayload): AgoraCallCredentials {
        val uid = stableAgoraUid(Firebase.auth.currentUser?.uid.orEmpty())
        val result = FunctionsClient.callMap(
            "getAgoraRtcToken",
            mapOf(
                "sessionId" to call.callId,
                "channelName" to call.agoraChannelName,
                "uid" to uid,
                "requestedRole" to "publisher"
            )
        ).orEmpty()
        val token = result["token"] as? String ?: ""
        val appId = result["appId"] as? String ?: ""
        check(token.isNotBlank() && appId.isNotBlank()) { "Could not obtain call credentials." }
        return AgoraCallCredentials(token = token, appId = appId, uid = uid)
    }

    fun observeTerminalState(callId: String, onTerminal: () -> Unit): ListenerRegistration {
        return Firebase.firestore.collection(CALL_SESSIONS).document(callId)
            .addSnapshotListener { snapshot, _ ->
                val status = snapshot?.getString("status")?.trim()?.lowercase().orEmpty()
                if (status in terminalStates) onTerminal()
            }
    }

    /** Mirrors iOS `stableAgoraUid(for:)`, which uses Java String.hashCode semantics. */
    fun stableAgoraUid(firebaseUid: String): Int {
        var hash = 0
        firebaseUid.trim().forEach { character -> hash = hash * 31 + character.code }
        return when (hash) {
            Int.MIN_VALUE, 0 -> 1
            else -> abs(hash)
        }
    }

    private fun DocumentSnapshot.isRingingFor(call: IncomingCallPayload, uid: String): Boolean {
        val status = getString("status")?.trim()?.lowercase().orEmpty()
        val participants = get("participantIds") as? List<*> ?: emptyList<Any>()
        val isInvited = getString("receiverId")?.trim() == uid || participants.any { it == uid }
        return exists() && status == "ringing" &&
            isInvited &&
            getString("callerId")?.trim() == call.callerId &&
            getString("chatId")?.trim() == call.chatId &&
            getString("agoraChannelName")?.trim() == call.agoraChannelName
    }

    private fun DocumentSnapshot.isGroupCall(): Boolean {
        val participants = get("participantIds") as? List<*> ?: emptyList<Any>()
        return getBoolean("isGroup") == true || participants.size > 1
    }
}
