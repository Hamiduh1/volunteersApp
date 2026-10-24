package com.example.volunteersApp.push

import android.Manifest
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.media.AudioAttributes
import android.media.RingtoneManager
import android.os.Build
import androidx.core.app.ActivityCompat
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat
import com.example.volunteersApp.calls.IncomingCallActivity
import com.example.volunteersApp.calls.IncomingCallPayload

/** Builds Android's equivalent of iOS CallKit's incoming-call presentation. */
object IncomingCallNotifications {
    const val CHANNEL_ID = "incoming_calls"
    const val ACTION_ANSWER = "com.example.volunteersApp.calls.ANSWER"
    const val ACTION_DECLINE = "com.example.volunteersApp.calls.DECLINE"

    fun show(context: Context, call: IncomingCallPayload): Boolean {
        if (!call.isForSignedInRecipient() || !canPostNotifications(context)) return false
        ensureChannel(context)

        val openCall = IncomingCallActivity.newIntent(context, call)
        val fullScreenIntent = PendingIntent.getActivity(
            context,
            requestCode(call, "open"),
            openCall,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )
        val answerIntent = PendingIntent.getBroadcast(
            context,
            requestCode(call, "answer"),
            call.putInto(Intent(context, IncomingCallActionReceiver::class.java).setAction(ACTION_ANSWER)),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )
        val declineIntent = PendingIntent.getBroadcast(
            context,
            requestCode(call, "decline"),
            call.putInto(Intent(context, IncomingCallActionReceiver::class.java).setAction(ACTION_DECLINE)),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )

        val label = if (call.isVideo) "Incoming video call" else "Incoming voice call"
        val notification = NotificationCompat.Builder(context, CHANNEL_ID)
            .setSmallIcon(android.R.drawable.sym_call_incoming)
            .setContentTitle(call.callerName)
            .setContentText(label)
            .setCategory(NotificationCompat.CATEGORY_CALL)
            .setPriority(NotificationCompat.PRIORITY_MAX)
            .setVisibility(NotificationCompat.VISIBILITY_PUBLIC)
            .setOngoing(true)
            .setAutoCancel(false)
            .setContentIntent(fullScreenIntent)
            .setFullScreenIntent(fullScreenIntent, true)
            .addAction(android.R.drawable.sym_action_call, "Answer", answerIntent)
            .addAction(android.R.drawable.ic_menu_close_clear_cancel, "Decline", declineIntent)
            .build()

        NotificationManagerCompat.from(context).notify(notificationId(call.callId), notification)
        return true
    }

    fun dismiss(context: Context, callId: String) {
        NotificationManagerCompat.from(context).cancel(notificationId(callId))
    }

    private fun ensureChannel(context: Context) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val ringtone = RingtoneManager.getDefaultUri(RingtoneManager.TYPE_RINGTONE)
        val attributes = AudioAttributes.Builder()
            .setUsage(AudioAttributes.USAGE_NOTIFICATION_RINGTONE)
            .build()
        val channel = NotificationChannel(
            CHANNEL_ID,
            "Incoming calls",
            NotificationManager.IMPORTANCE_HIGH
        ).apply {
            description = "Rings for incoming Volunteers calls"
            setSound(ringtone, attributes)
            lockscreenVisibility = android.app.Notification.VISIBILITY_PUBLIC
        }
        context.getSystemService(NotificationManager::class.java).createNotificationChannel(channel)
    }

    private fun canPostNotifications(context: Context): Boolean =
        Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU ||
            ActivityCompat.checkSelfPermission(context, Manifest.permission.POST_NOTIFICATIONS) == PackageManager.PERMISSION_GRANTED

    private fun notificationId(callId: String): Int = callId.hashCode()

    private fun requestCode(call: IncomingCallPayload, action: String): Int =
        31 * call.callId.hashCode() + action.hashCode()
}
