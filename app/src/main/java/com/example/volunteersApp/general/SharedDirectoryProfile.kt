package com.example.volunteersApp.general

import com.example.volunteersApp.firebase.FirestoreCollection
import com.example.volunteersApp.wallet.normalizeGlobalCountryIso
import com.google.firebase.firestore.FieldValue
import com.google.firebase.firestore.FirebaseFirestore
import com.google.firebase.firestore.SetOptions
import kotlinx.coroutines.tasks.await

/**
 * Name, phone, and photo keys that both Android and iOS read for the user directory.
 * Writes fill missing aliases. A non-active profileStatus is left unchanged.
 */
object SharedDirectoryProfile {
    private val placeholderNames = setOf(
        "anonymous", "anonymous user", "unknown", "unknown user", "a user", "user", "member", "null", "n/a"
    )
    private val photoKeys = listOf(
        "profileImageUrl", "profilePictureUrl", "profilePicUrl", "avatarUrl"
    )

    fun displayName(data: Map<String, Any?>): String? {
        val firstLast = listOf(data["firstName"] as? String, data["lastName"] as? String)
            .mapNotNull { it?.trim()?.takeIf(String::isNotBlank) }
            .joinToString(" ")
        return listOf(
            data["name"] as? String,
            data["displayName"] as? String,
            data["fullName"] as? String,
            firstLast,
            data["username"] as? String,
            data["organizationName"] as? String,
            data["companyName"] as? String
        ).mapNotNull { it?.trim()?.takeIf(String::isNotBlank) }
            .firstOrNull { it.lowercase() !in placeholderNames }
    }

    fun nameFields(name: String, username: String = "", phone: String = "", country: String = ""): Map<String, Any> {
        val cleanName = name.trim()
        val parts = cleanName.split(Regex("\\s+")).filter { it.isNotBlank() }
        val countryCode = normalizeGlobalCountryIso(country)
        val payload = mutableMapOf<String, Any>(
            "name" to cleanName,
            "displayName" to cleanName,
            "fullName" to cleanName
        )
        username.trim().takeIf { it.isNotEmpty() }?.let { payload["username"] = it }
        phone.trim().takeIf { it.isNotEmpty() }?.let {
            payload["phoneNumber"] = it
            payload["phone"] = it
        }
        country.trim().takeIf { it.isNotEmpty() }?.let { payload["country"] = it }
        countryCode.takeIf { it.isNotEmpty() }?.let { payload["countryCode"] = it }
        parts.firstOrNull()?.let { payload["firstName"] = it }
        payload["lastName"] = if (parts.size > 1) parts.drop(1).joinToString(" ") else ""
        return payload
    }

    fun photoFields(url: String): Map<String, Any> =
        photoKeys.associateWith { url.trim() }

    fun photoUrl(data: Map<String, Any?>): String? =
        photoKeys.firstNotNullOfOrNull { key ->
            (data[key] as? String)?.trim()?.takeIf { it.isNotEmpty() }
        }

    suspend fun ensure(db: FirebaseFirestore, uid: String, existing: Map<String, Any>? = null) {
        val cleanUid = uid.trim()
        if (cleanUid.isEmpty()) return
        val data = existing ?: db.collection(FirestoreCollection.USERS)
            .document(cleanUid)
            .get()
            .await()
            .data
            ?: return
        val name = displayName(data) ?: return
        val phone = firstString(data, "phoneNumber", "phone")
        val country = firstString(data, "country")
        val countryCode = normalizeGlobalCountryIso(country).ifBlank {
            firstString(data, "countryCode")
        }
        val payload = mutableMapOf<String, Any>()
        fun fillBlank(key: String, value: String) {
            if (value.isNotEmpty() && firstString(data, key).isEmpty()) {
                payload[key] = value
            }
        }
        fillBlank("name", name)
        fillBlank("displayName", name)
        fillBlank("fullName", name)
        fillBlank("phoneNumber", phone)
        fillBlank("phone", phone)
        fillBlank("countryCode", countryCode)
        val parts = name.split(Regex("\\s+")).filter { it.isNotBlank() }
        parts.firstOrNull()?.let { fillBlank("firstName", it) }
        if (parts.size > 1) {
            fillBlank("lastName", parts.drop(1).joinToString(" "))
        }
        val photo = firstString(data, *photoKeys.toTypedArray())
        if (photo.isNotEmpty()) {
            photoKeys.forEach { key -> fillBlank(key, photo) }
        }
        if (payload.isEmpty()) return
        payload["updatedAt"] = FieldValue.serverTimestamp()
        db.collection(FirestoreCollection.USERS)
            .document(cleanUid)
            .set(payload, SetOptions.merge())
            .await()
    }

    private fun firstString(data: Map<String, Any?>, vararg keys: String): String =
        keys.firstNotNullOfOrNull { key ->
            (data[key] as? String)?.trim()?.takeIf { it.isNotEmpty() }
        }.orEmpty()
}
