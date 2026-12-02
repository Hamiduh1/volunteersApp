package com.example.volunteersApp.firebase

import android.util.Log
import com.google.firebase.Firebase
import com.google.firebase.firestore.DocumentSnapshot
import com.google.firebase.firestore.firestore
import kotlinx.coroutines.tasks.await
import java.util.Locale

/**
 * Server-side enroll for organizers/{uid} and employers/{uid}.
 * Clients must not create those companion docs (rules: create false).
 */
object RoleCompanionEnrollment {
    private const val TAG = "RoleCompanionEnroll"

    fun resolveRole(userDoc: DocumentSnapshot): String? {
        return sequenceOf(
            userDoc.getString("role"),
            userDoc.getString("userRole"),
            userDoc.getString("userType")
        )
            .mapNotNull { it?.trim()?.lowercase(Locale.ROOT)?.takeIf(String::isNotEmpty) }
            .firstOrNull()
    }

    fun resolveOrganizationName(userDoc: DocumentSnapshot, fallback: String = "Organization"): String {
        return sequenceOf(
            userDoc.getString("organizationName"),
            userDoc.getString("companyName"),
            userDoc.getString("name")
        )
            .mapNotNull { it?.trim()?.takeIf(String::isNotEmpty) }
            .firstOrNull()
            ?: fallback
    }

    /**
     * Calls enrollAsEmployer / enrollAsOrganizer when role matches.
     * Returns true on success; false on soft failure (logged). Throws nothing for soft path.
     */
    suspend fun enrollForRoleSoft(
        role: String?,
        organizationName: String?,
        email: String?
    ): Boolean {
        val normalizedRole = role?.trim()?.lowercase(Locale.ROOT) ?: return false
        val org = organizationName?.trim().orEmpty()
        if (org.length < 2) {
            Log.w(TAG, "Skipping enroll for role=$normalizedRole: organization name too short")
            return false
        }
        val payload = mapOf(
            "organizationName" to org,
            "email" to (email?.trim().orEmpty())
        )
        return when (normalizedRole) {
            "employer" -> callEnrollSoft(CallableFunction.ENROLL_AS_EMPLOYER, payload)
            "organizer" -> callEnrollSoft(CallableFunction.ENROLL_AS_ORGANIZER, payload)
            else -> false
        }
    }

    /**
     * Reads users/{uid} and soft-enrolls employer/organizer after verification.
     */
    suspend fun enrollFromUserDocSoft(uid: String, emailFallback: String?): Boolean {
        return runCatching {
            val userDoc = Firebase.firestore.collection(FirestoreCollection.USERS).document(uid).get().await()
            if (!userDoc.exists()) {
                Log.w(TAG, "enrollFromUserDocSoft: users/$uid missing")
                return false
            }
            val role = resolveRole(userDoc) ?: return false
            if (role != "employer" && role != "organizer") return false
            enrollForRoleSoft(
                role = role,
                organizationName = resolveOrganizationName(userDoc),
                email = emailFallback
                    ?: userDoc.getString("email")
                    ?: userDoc.getString("contactEmail")
            )
        }.getOrElse { error ->
            Log.w(TAG, "enrollFromUserDocSoft failed for uid=$uid", error)
            false
        }
    }

    /**
     * Ensures companion doc exists via enroll, then returns true if ready for client merge updates.
     * Throws with a user-facing message when enroll cannot complete.
     */
    suspend fun ensureCompanionExists(
        uid: String,
        companionCollection: String,
        enrollFunction: String,
        organizationName: String,
        email: String?
    ) {
        val companionSnap = Firebase.firestore.collection(companionCollection).document(uid).get().await()
        if (companionSnap.exists()) return

        val org = organizationName.trim()
        if (org.length < 2) {
            throw IllegalStateException(
                "Finish verification and set your organization name before updating this profile."
            )
        }
        FunctionsClient.callMap(
            enrollFunction,
            mapOf(
                "organizationName" to org,
                "email" to (email?.trim().orEmpty())
            )
        )
    }

    private suspend fun callEnrollSoft(functionName: String, payload: Map<String, Any>): Boolean {
        return runCatching {
            FunctionsClient.callMap(functionName, payload)
            true
        }.getOrElse { error ->
            Log.w(TAG, "$functionName failed (soft)", error)
            false
        }
    }
}
