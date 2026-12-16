package com.example.volunteersApp.streams

import com.example.volunteersApp.firebase.CallableFunction
import com.example.volunteersApp.firebase.FunctionsClient
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import org.json.JSONObject
import java.net.HttpURLConnection
import java.net.URL
import java.net.URLEncoder

/** A live RTC token plus the Agora uid it was minted for; the channel must be joined with [uid]. */
data class LiveRtcCredentials(val token: String, val uid: Int)

data class LiveShareGrantResult(
    val granted: Boolean,
    val state: String,
)

object LiveRepository {

    /**
     * Shared iOS/Android contract: the token endpoint is authoritative for the Agora uid, so callers
     * join with the returned uid. [uid] is only a request hint and the fallback for older backends.
     */
    suspend fun fetchAgoraRtcCredentials(
        sessionId: String,
        channelName: String,
        role: LiveRtcJoinRole,
        uid: Int,
        shareAccessToken: String? = null,
    ): LiveRtcCredentials {
        val data = hashMapOf<String, Any>(
            "sessionId" to sessionId,
            "channelName" to channelName,
            "role" to role.agoraRole,
            "requestedRole" to role.agoraRole,
            "uid" to uid,
            "liveSession" to true,
        )
        shareAccessToken?.trim()?.takeIf { it.isNotBlank() }?.let {
            data["shareAccessToken"] = it
        }
        val resultMap = FunctionsClient.callMap(CallableFunction.GET_AGORA_RTC_TOKEN, data)
            ?: throw IllegalStateException("No token response from server.")
        val token = resultMap["token"] as? String
        val tokenRequired = resultMap["tokenRequired"] as? Boolean ?: true
        if (tokenRequired && token.isNullOrBlank()) {
            throw IllegalStateException("Failed to parse Agora token from response.")
        }
        // Agora uids are unsigned 32-bit; values above Int.MAX_VALUE wrap to the same bits in an Int.
        val serverUid = when (val raw = resultMap["uid"] ?: resultMap["agoraUid"]) {
            is Number -> raw.toLong()
            is String -> raw.trim().toLongOrNull()
            else -> null
        }?.takeIf { it in 1L..0xFFFF_FFFFL }?.toInt()
        return LiveRtcCredentials(token = token.orEmpty(), uid = serverUid ?: uid)
    }

    suspend fun fetchAgoraRtcToken(
        sessionId: String,
        channelName: String,
        role: LiveRtcJoinRole,
        uid: Int,
        shareAccessToken: String? = null,
    ): String {
        val data = hashMapOf<String, Any>(
            "sessionId" to sessionId,
            "channelName" to channelName,
            "role" to role.agoraRole,
            "requestedRole" to role.agoraRole,
            "uid" to uid,
            // Keeps the live token path separate from legacy call-channel token requests.
            "liveSession" to true,
        )
        shareAccessToken?.trim()?.takeIf { it.isNotBlank() }?.let {
            data["shareAccessToken"] = it
        }
        val resultMap = FunctionsClient.callMap(CallableFunction.GET_AGORA_RTC_TOKEN, data)
            ?: throw IllegalStateException("No token response from server.")
        val token = resultMap["token"] as? String
        val tokenRequired = resultMap["tokenRequired"] as? Boolean ?: true
        if (tokenRequired && token.isNullOrBlank()) {
            throw IllegalStateException("Failed to parse Agora token from response.")
        }
        return token.orEmpty()
    }

    suspend fun resolveLiveShareAccess(shareAccessToken: String): LiveShareAccessResolution =
        withContext(Dispatchers.IO) {
            val encodedToken = URLEncoder.encode(shareAccessToken.trim(), Charsets.UTF_8.name())
            val endpoint = "${LiveShareConstants.RESOLVE_SHARE_ACCESS_URL}?token=$encodedToken"
            val connection = (URL(endpoint).openConnection() as HttpURLConnection).apply {
                requestMethod = "GET"
                connectTimeout = 15_000
                readTimeout = 15_000
            }
            try {
                val statusCode = connection.responseCode
                val body = (if (statusCode in 200..299) {
                    connection.inputStream
                } else {
                    connection.errorStream
                })?.bufferedReader()?.use { it.readText() }.orEmpty()
                val json = runCatching { JSONObject(body) }.getOrNull()
                parseLiveShareAccessResolution(json, statusCode in 200..299)
            } finally {
                connection.disconnect()
            }
        }

    /** Host-only signed link for app + web live viewing (`/live?...`). */
    suspend fun createLiveShareAccessLink(sessionId: String, kind: String? = null): String {
        val data = hashMapOf<String, Any>("sessionId" to sessionId)
        kind?.trim()?.takeIf { it.isNotBlank() }?.let { data["kind"] = it }
        return extractUrl(
            FunctionsClient.callMap(
                CallableFunction.CREATE_LIVE_SHARE_ACCESS_LINK,
                data
            ),
            "live share"
        )
    }

    /**
     * Invite-only and followers-only share-link viewers cannot read the session until
     * the server writes `invited_viewers/{uid}`. Call this before Firestore listeners.
     */
    suspend fun grantLiveShareViewerAccess(sessionId: String, shareAccessToken: String): LiveShareGrantResult {
        val resultMap = FunctionsClient.callMap(
            CallableFunction.GRANT_LIVE_SHARE_VIEWER_ACCESS,
            mapOf(
                "sessionId" to sessionId,
                "shareAccessToken" to shareAccessToken,
            )
        ) ?: throw IllegalStateException("No invite access response from server.")
        return LiveShareGrantResult(
            granted = resultMap["granted"] as? Boolean ?: false,
            state = (resultMap["state"] as? String).orEmpty(),
        )
    }

    /** Short-lived replay URL. Shared-link viewers present the signed replay token for renewal. */
    suspend fun createLiveReplayAccessLink(
        sessionId: String,
        purpose: String? = null,
        shareAccessToken: String? = null,
    ): String {
        val data = hashMapOf<String, Any>("sessionId" to sessionId)
        purpose?.trim()?.takeIf { it.isNotBlank() }?.let { data["purpose"] = it }
        shareAccessToken?.trim()?.takeIf { it.isNotBlank() }?.let { data["shareAccessToken"] = it }
        return extractUrl(
            FunctionsClient.callMap(
                CallableFunction.CREATE_LIVE_REPLAY_ACCESS_LINK,
                data
            ),
            "replay access"
        )
    }

    private fun extractUrl(resultMap: Map<String, Any?>?, context: String): String {
        if (resultMap == null) {
            throw IllegalStateException("No $context response from server.")
        }
        val keys = listOf("url", "shareUrl", "accessUrl", "link", "playbackUrl")
        for (key in keys) {
            val value = resultMap[key] as? String
            if (!value.isNullOrBlank()) return value.trim()
        }
        throw IllegalStateException("Failed to parse $context URL from response.")
    }
}
