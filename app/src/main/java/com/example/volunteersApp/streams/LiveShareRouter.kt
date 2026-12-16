package com.example.volunteersApp.streams

import android.content.Context
import com.example.volunteersApp.firebase.FirestoreCollection
import com.google.firebase.Firebase
import com.google.firebase.firestore.FirebaseFirestoreException
import com.google.firebase.firestore.firestore
import kotlinx.coroutines.tasks.await

object LiveShareRouter {

    suspend fun launch(context: Context, target: LiveLaunchTarget) {
        val sessionId = target.sessionId.trim()
        if (sessionId.isBlank()) {
            throw IllegalStateException("Live session id is missing.")
        }
        if (!LiveLaunchIntent.isValidLiveDocId(sessionId)) {
            throw IllegalStateException("This live link is invalid.")
        }

        val shareToken = target.shareAccessToken?.trim()?.ifBlank { null }
        if (!shareToken.isNullOrBlank()) {
            val resolved = LiveRepository.resolveLiveShareAccess(shareToken)
            if (!resolved.valid) {
                throw IllegalStateException("This live invite link is invalid or expired.")
            }
            val resolvedSessionId = resolved.sessionId.takeIf { LiveLaunchIntent.isValidLiveDocId(it) } ?: sessionId
            val resolvedHostId = resolved.hostId.ifBlank { target.hostId.orEmpty() }
            if (target.hostId != null && resolvedHostId.isNotBlank() && target.hostId != resolvedHostId) {
                throw IllegalStateException("This live invite link does not match the host.")
            }
            if (resolved.isReplayHandoff) {
                context.startActivity(
                    LiveArchivePlayerIntent.create(
                        context = context,
                        sessionId = resolvedSessionId,
                        title = resolved.title.ifBlank { "Live Replay" },
                        shareAccessToken = shareToken,
                    )
                )
                return
            }
            val grant = LiveRepository.grantLiveShareViewerAccess(resolvedSessionId, shareToken)
            if (!grant.granted) {
                if (grant.state.equals("ended", ignoreCase = true) || resolved.isReplayHandoff) {
                    context.startActivity(
                        LiveArchivePlayerIntent.create(
                            context = context,
                            sessionId = resolvedSessionId,
                            title = resolved.title.ifBlank { "Live Replay" },
                            shareAccessToken = shareToken,
                        )
                    )
                    return
                }
                throw IllegalStateException("This live invite link is invalid or expired.")
            }
            context.startActivity(
                LiveLaunchIntent.liveRoomIntent(
                    context = context,
                    target = target.copy(
                        sessionId = resolvedSessionId,
                        hostId = resolvedHostId.ifBlank { target.hostId },
                    ),
                    isHost = false,
                )
            )
            return
        }

        // A denied read (followers-only, ended private replay) must not surface Firestore's raw error;
        // the room explains access in its own words.
        val session = try {
            Firebase.firestore
                .collection(FirestoreCollection.LIVE_SESSIONS)
                .document(sessionId)
                .get()
                .await()
                .toLiveSession()
        } catch (e: FirebaseFirestoreException) {
            if (e.code != FirebaseFirestoreException.Code.PERMISSION_DENIED) throw e
            // Tokenless canonical links cannot read invite-only live docs or shared-link ended
            // replays. Opening the archive player lets authorized replay minting decide access.
            context.startActivity(
                LiveArchivePlayerIntent.create(
                    context = context,
                    sessionId = sessionId,
                    title = "Live Replay",
                )
            )
            return
        }

        if (session != null) {
            target.hostId?.takeIf { it.isNotBlank() }?.let { expectedHost ->
                if (session.hostId.isNotBlank() && expectedHost != session.hostId) {
                    throw IllegalStateException("This live session link does not match the host.")
                }
            }
            if (session.isEnded) {
                context.startActivity(
                    LiveArchivePlayerIntent.create(
                        context = context,
                        sessionId = session.sessionId,
                        title = session.title,
                    )
                )
                return
            }
        }

        context.startActivity(LiveLaunchIntent.liveRoomIntent(context, target, isHost = false))
    }
}
