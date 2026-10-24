package com.example.volunteersApp.session

import com.google.firebase.FirebaseApp
import java.util.UUID

/** Stable, opaque installation ID for the one-active-phone account policy. */
object DeviceSessionIdentity {
    private const val PREFS = "device_session"
    private const val KEY = "installation_id"

    val value: String by lazy {
        val context = FirebaseApp.getInstance().applicationContext
        val preferences = context.getSharedPreferences(PREFS, 0)
        preferences.getString(KEY, null)?.takeIf { it.isNotBlank() }
            ?: UUID.randomUUID().toString().replace("-", "").also { generated ->
                preferences.edit().putString(KEY, generated).apply()
            }
    }
}
