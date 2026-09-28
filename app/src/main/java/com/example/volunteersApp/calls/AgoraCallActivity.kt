package com.example.volunteersApp.calls

import android.Manifest
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Bundle
import android.view.SurfaceView
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.material3.Button
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.unit.dp
import androidx.compose.ui.viewinterop.AndroidView
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import androidx.lifecycle.lifecycleScope
import com.example.volunteersApp.ui.theme.VolunteersAppTheme
import io.agora.rtc2.ChannelMediaOptions
import io.agora.rtc2.Constants
import io.agora.rtc2.IRtcEngineEventHandler
import io.agora.rtc2.RtcEngine
import io.agora.rtc2.RtcEngineConfig
import io.agora.rtc2.video.VideoCanvas
import kotlinx.coroutines.launch

/**
 * Android peer of iOS `ChatCallView`. Credentials are issued per call session by Cloud Functions;
 * no Agora certificate or provider secret is shipped to Android.
 */
class AgoraCallActivity : ComponentActivity() {
    private var call: IncomingCallPayload? = null
    private var engine: RtcEngine? = null
    private var terminalListener: com.google.firebase.firestore.ListenerRegistration? = null
    private var localSurface: SurfaceView? = null
    private var remoteSurface: SurfaceView? = null
    private var hasEnded = false

    private var statusText by mutableStateOf("Connecting…")
    private var errorMessage by mutableStateOf<String?>(null)
    private var remoteConnected by mutableStateOf(false)

    private val eventHandler = object : IRtcEngineEventHandler() {
        override fun onJoinChannelSuccess(channel: String?, uid: Int, elapsed: Int) {
            runOnUiThread { statusText = "Connected" }
        }

        override fun onUserJoined(uid: Int, elapsed: Int) {
            runOnUiThread {
                remoteConnected = true
                if (call?.isVideo == true && remoteSurface == null) {
                    remoteSurface = SurfaceView(this@AgoraCallActivity)
                    engine?.setupRemoteVideo(VideoCanvas(remoteSurface, Constants.RENDER_MODE_HIDDEN, uid))
                }
            }
        }

        override fun onUserOffline(uid: Int, reason: Int) {
            runOnUiThread { remoteConnected = false }
        }

        override fun onError(err: Int) {
            runOnUiThread { errorMessage = "Call connection error ($err)." }
        }
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        val incoming = IncomingCallPayload.fromIntent(intent)
        if (incoming == null || !incoming.isForSignedInRecipient()) {
            finish()
            return
        }
        call = incoming
        if (incoming.isVideo) localSurface = SurfaceView(this)

        setContent {
            VolunteersAppTheme {
                Box(
                    modifier = Modifier.fillMaxSize().background(Color.Black),
                    contentAlignment = Alignment.Center
                ) {
                    Column(
                        horizontalAlignment = Alignment.CenterHorizontally,
                        verticalArrangement = Arrangement.Center,
                        modifier = Modifier.padding(28.dp)
                    ) {
                        Text(incoming.callerName, color = Color.White, style = MaterialTheme.typography.headlineMedium)
                        Text(statusText, color = Color.White, modifier = Modifier.padding(top = 8.dp))
                        if (incoming.isVideo) {
                            remoteSurface?.let { surface ->
                                AndroidView(
                                    factory = { surface },
                                    modifier = Modifier.fillMaxWidth().height(280.dp).padding(top = 16.dp)
                                )
                            } ?: Text(
                                "Waiting for video…",
                                color = Color.White,
                                modifier = Modifier.padding(top = 8.dp)
                            )
                            localSurface?.let { surface ->
                                AndroidView(
                                    factory = { surface },
                                    modifier = Modifier.fillMaxWidth().height(120.dp).padding(top = 12.dp)
                                )
                            }
                        }
                        errorMessage?.let {
                            Text(it, color = MaterialTheme.colorScheme.error, modifier = Modifier.padding(top = 12.dp))
                        }
                        Button(onClick = ::endCall, modifier = Modifier.padding(top = 28.dp)) {
                            Text("End call")
                        }
                    }
                }
            }
        }

        terminalListener = CallSessionRepository.observeTerminalState(incoming.callId) {
            runOnUiThread {
                if (!isFinishing) {
                    hasEnded = true
                    finish()
                }
            }
        }
        connectWhenPermitted()
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == MEDIA_PERMISSION_REQUEST && grantResults.all { it == PackageManager.PERMISSION_GRANTED }) {
            connect()
        } else if (requestCode == MEDIA_PERMISSION_REQUEST) {
            errorMessage = "Microphone permission is required for calls."
        }
    }

    override fun onDestroy() {
        terminalListener?.remove()
        engine?.let { rtc ->
            rtc.leaveChannel()
            RtcEngine.destroy()
        }
        engine = null
        super.onDestroy()
    }

    private fun connectWhenPermitted() {
        val incoming = call ?: return
        val requiredPermissions = buildList {
            add(Manifest.permission.RECORD_AUDIO)
            if (incoming.isVideo) add(Manifest.permission.CAMERA)
        }
        val missing = requiredPermissions.filter {
            ContextCompat.checkSelfPermission(this, it) != PackageManager.PERMISSION_GRANTED
        }
        if (missing.isEmpty()) {
            connect()
        } else {
            ActivityCompat.requestPermissions(this, missing.toTypedArray(), MEDIA_PERMISSION_REQUEST)
        }
    }

    private fun connect() {
        val incoming = call ?: return
        lifecycleScope.launch {
            try {
                val credentials = CallSessionRepository.requestAgoraCredentials(incoming)
                val config = RtcEngineConfig().apply {
                    mContext = applicationContext
                    mAppId = credentials.appId
                    mEventHandler = eventHandler
                }
                val rtc = RtcEngine.create(config)
                engine = rtc
                rtc.enableAudio()
                rtc.setDefaultAudioRouteToSpeakerphone(incoming.isVideo)
                if (incoming.isVideo) {
                    rtc.enableVideo()
                    localSurface?.let { surface ->
                        rtc.setupLocalVideo(VideoCanvas(surface, Constants.RENDER_MODE_HIDDEN, 0))
                    }
                    rtc.startPreview()
                }
                val options = ChannelMediaOptions().apply {
                    channelProfile = Constants.CHANNEL_PROFILE_COMMUNICATION
                    clientRoleType = Constants.CLIENT_ROLE_BROADCASTER
                    autoSubscribeAudio = true
                    autoSubscribeVideo = true
                    publishMicrophoneTrack = true
                    publishCameraTrack = incoming.isVideo
                }
                val result = rtc.joinChannel(credentials.token, incoming.agoraChannelName, credentials.uid, options)
                check(result == 0) { "Could not join this call ($result)." }
            } catch (error: Exception) {
                errorMessage = error.message ?: "Could not connect this call."
                statusText = "Connection failed"
            }
        }
    }

    private fun endCall() {
        val incoming = call ?: return
        if (hasEnded) {
            finish()
            return
        }
        hasEnded = true
        lifecycleScope.launch {
            runCatching { CallSessionRepository.endAcceptedCall(incoming) }
            finish()
        }
    }

    companion object {
        private const val MEDIA_PERMISSION_REQUEST = 409

        fun newIntent(context: Context, call: IncomingCallPayload): Intent =
            call.putInto(Intent(context, AgoraCallActivity::class.java)).apply {
                flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP
            }
    }
}
