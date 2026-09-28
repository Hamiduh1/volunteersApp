package com.example.volunteersApp

import android.app.Application
import com.google.firebase.FirebaseApp
import com.google.firebase.appcheck.AppCheckProviderFactory
import com.google.firebase.appcheck.FirebaseAppCheck
import com.google.firebase.appcheck.playintegrity.PlayIntegrityAppCheckProviderFactory

/** Installs the App Check provider before any protected Cloud Function is called. */
class VolunteersApplication : Application() {
    override fun onCreate() {
        super.onCreate()
        FirebaseApp.initializeApp(this)
        val provider = debugAppCheckProviderOrNull()
            ?: PlayIntegrityAppCheckProviderFactory.getInstance()
        FirebaseAppCheck.getInstance().installAppCheckProviderFactory(provider)
    }

    /**
     * The debug dependency only exists in the debug variant. Reflection keeps the release APK
     * free of it while retaining a real Debug App Check flow for local Android testing.
     */
    private fun debugAppCheckProviderOrNull(): AppCheckProviderFactory? {
        if (!BuildConfig.DEBUG) return null
        return runCatching {
            val factoryClass = Class.forName("com.google.firebase.appcheck.debug.DebugAppCheckProviderFactory")
            factoryClass.getMethod("getInstance").invoke(null) as AppCheckProviderFactory
        }.getOrNull()
    }
}
