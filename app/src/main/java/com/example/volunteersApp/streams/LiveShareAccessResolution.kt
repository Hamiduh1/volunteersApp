package com.example.volunteersApp.streams

import org.json.JSONObject

data class LiveShareAccessResolution(
    val valid: Boolean = false,
    val sessionId: String = "",
    val hostId: String = "",
    val status: String = "",
    val title: String = "",
    val replayReady: Boolean = false,
    val purpose: String = "",
) {
    val isReplayHandoff: Boolean
        get() {
            val normalized = status.trim().lowercase()
            return replayReady ||
                purpose.equals("replay", ignoreCase = true) ||
                normalized in setOf("ended", "replay", "processing", "completed", "closed")
        }
}

internal fun parseLiveShareAccessResolution(
    json: JSONObject?,
    httpOk: Boolean,
): LiveShareAccessResolution {
    if (json == null) return LiveShareAccessResolution()
    val state = json.optString("state").trim()
    val status = json.optString("status").trim().ifBlank { state }
    val sessionId = json.optString("sessionId").trim()
    val success = json.optBoolean("success", false) || json.optBoolean("valid", false)
    val replayReady = json.optBoolean("replayReady", false) || state.equals("replay", ignoreCase = true)
    val endedLike = status.equals("ended", ignoreCase = true) ||
        status.equals("processing", ignoreCase = true) ||
        state.equals("ended", ignoreCase = true) ||
        state.equals("processing", ignoreCase = true)
    val accepted = sessionId.isNotBlank() && (
        (httpOk && success) ||
            endedLike
        )
    return LiveShareAccessResolution(
        valid = accepted,
        sessionId = sessionId,
        hostId = json.optString("hostId").trim(),
        status = status,
        title = json.optString("title").trim(),
        replayReady = replayReady,
        purpose = json.optString("purpose").trim()
            .ifBlank { json.optString("kind").trim() }
            .ifBlank { json.optString("accessType").trim() }
            .ifBlank { if (replayReady || state.equals("replay", ignoreCase = true)) "replay" else state },
    )
}
