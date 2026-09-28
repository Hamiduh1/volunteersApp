package com.example.volunteersApp.calls

import android.content.Context
import android.content.Intent
import android.os.Build
import android.os.Bundle
import android.view.WindowManager
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.material3.Button
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Text
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.unit.dp
import androidx.lifecycle.lifecycleScope
import com.example.volunteersApp.push.IncomingCallNotifications
import com.example.volunteersApp.ui.theme.VolunteersAppTheme
import kotlinx.coroutines.launch

/** Lock-screen answer screen. It never joins Agora until the recipient explicitly answers. */
class IncomingCallActivity : ComponentActivity() {
    private var call: IncomingCallPayload? = null
    private var isProcessing by mutableStateOf(false)
    private var errorMessage by mutableStateOf<String?>(null)

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        val incoming = IncomingCallPayload.fromIntent(intent)
        if (incoming == null || !incoming.isForSignedInRecipient()) {
            finish()
            return
        }
        call = incoming
        showOverLockScreen()

        setContent {
            VolunteersAppTheme {
                Column(
                    modifier = Modifier.fillMaxSize().padding(32.dp),
                    verticalArrangement = Arrangement.Center,
                    horizontalAlignment = Alignment.CenterHorizontally
                ) {
                    Text(incoming.callerName, style = MaterialTheme.typography.headlineMedium)
                    Text(
                        if (incoming.isVideo) "Incoming video call" else "Incoming voice call",
                        modifier = Modifier.padding(top = 8.dp, bottom = 28.dp)
                    )
                    Button(enabled = !isProcessing, onClick = ::answer) { Text("Answer") }
                    OutlinedButton(
                        enabled = !isProcessing,
                        onClick = ::decline,
                        modifier = Modifier.padding(top = 12.dp)
                    ) { Text("Decline") }
                    errorMessage?.let { Text(it, color = MaterialTheme.colorScheme.error, modifier = Modifier.padding(top = 16.dp)) }
                }
            }
        }
    }

    override fun onDestroy() {
        call?.let { IncomingCallNotifications.dismiss(this, it.callId) }
        super.onDestroy()
    }

    private fun answer() {
        val incoming = call ?: return
        lifecycleScope.launch {
            isProcessing = true
            errorMessage = null
            val accepted = runCatching { CallSessionRepository.acceptIncomingCall(incoming) }.getOrDefault(false)
            isProcessing = false
            if (!accepted) {
                errorMessage = "This call is no longer available."
                return@launch
            }
            IncomingCallNotifications.dismiss(this@IncomingCallActivity, incoming.callId)
            startActivity(AgoraCallActivity.newIntent(this@IncomingCallActivity, incoming))
            finish()
        }
    }

    private fun decline() {
        val incoming = call ?: return
        lifecycleScope.launch {
            isProcessing = true
            runCatching { CallSessionRepository.declineIncomingCall(incoming) }
            IncomingCallNotifications.dismiss(this@IncomingCallActivity, incoming.callId)
            finish()
        }
    }

    private fun showOverLockScreen() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O_MR1) {
            setShowWhenLocked(true)
            setTurnScreenOn(true)
        } else {
            @Suppress("DEPRECATION")
            window.addFlags(
                WindowManager.LayoutParams.FLAG_SHOW_WHEN_LOCKED or
                    WindowManager.LayoutParams.FLAG_TURN_SCREEN_ON
            )
        }
    }

    companion object {
        fun newIntent(context: Context, call: IncomingCallPayload): Intent =
            call.putInto(Intent(context, IncomingCallActivity::class.java)).apply {
                flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP
            }
    }
}
