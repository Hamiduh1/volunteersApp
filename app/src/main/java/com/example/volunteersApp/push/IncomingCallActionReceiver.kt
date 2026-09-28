package com.example.volunteersApp.push

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import androidx.core.content.ContextCompat
import com.example.volunteersApp.calls.AgoraCallActivity
import com.example.volunteersApp.calls.CallSessionRepository
import com.example.volunteersApp.calls.IncomingCallActivity
import com.example.volunteersApp.calls.IncomingCallPayload
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.launch

/** Handles answer/decline directly from the lock-screen notification. */
class IncomingCallActionReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val call = IncomingCallPayload.fromIntent(intent) ?: return
        val pendingResult = goAsync()
        CoroutineScope(SupervisorJob() + Dispatchers.IO).launch {
            try {
                when (intent.action) {
                    IncomingCallNotifications.ACTION_ANSWER -> {
                        if (CallSessionRepository.acceptIncomingCall(call)) {
                            IncomingCallNotifications.dismiss(context, call.callId)
                            ContextCompat.startActivity(context, AgoraCallActivity.newIntent(context, call), null)
                        }
                    }
                    IncomingCallNotifications.ACTION_DECLINE -> {
                        CallSessionRepository.declineIncomingCall(call)
                        IncomingCallNotifications.dismiss(context, call.callId)
                    }
                }
            } finally {
                pendingResult.finish()
            }
        }
    }
}
