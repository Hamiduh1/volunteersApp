package com.example.volunteersApp.advertisement

import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Description
import androidx.compose.material.icons.filled.LocalOffer
import androidx.compose.material.icons.filled.PanTool
import androidx.compose.material.icons.filled.Search
import androidx.compose.material.icons.filled.Campaign
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import java.text.SimpleDateFormat
import java.util.Calendar
import java.util.Date
import java.util.Locale
import java.util.concurrent.TimeUnit

/** Must match `BULLETIN_AD_TYPES` in Cloud Functions. Only [AD] pays the listing fee. */
internal enum class BulletinAdType(
    val raw: String,
    val title: String,
    val pickerSubtitle: String,
    val icon: ImageVector,
    val tint: Color,
) {
    LOST("LOST", "Lost", "You lost something or someone", Icons.Default.Search, Color(0xFFDC2626)),
    FOUND("FOUND", "Found", "You found something", Icons.Default.PanTool, Color(0xFF16A34A)),
    NOTICE("NOTICE", "Notice", "Event, alert or community news", Icons.Default.Campaign, Color(0xFF2563EB)),
    DOCUMENT("DOCUMENT", "Document", "Lost or found ID, passport, papers", Icons.Default.Description, Color(0xFF4F46E5)),
    AD("AD", "Ad", "Advertise a service or business", Icons.Default.LocalOffer, Color(0xFFEA580C));

    val isFree: Boolean get() = this != AD
    val usesDate: Boolean get() = this != AD

    val titlePlaceholder: String
        get() = when (this) {
            LOST -> "Lost passport – John Doe"
            FOUND -> "Found black backpack at bus stop"
            NOTICE -> "Community clean-up this Saturday"
            DOCUMENT -> "Ghana Card – Ama K."
            AD -> "Phone screen repair, same day"
        }

    val descriptionPlaceholder: String
        get() = when (this) {
            LOST -> "Dark blue passport in a brown leather cover."
            FOUND -> "Describe it without giving away every detail, so the owner can prove it's theirs."
            NOTICE -> "What's happening and who it's for."
            DOCUMENT -> "Type of document and where it was. Never post ID numbers."
            AD -> "What you offer, prices and how to book."
        }

    val wherePlaceholder: String
        get() = when (this) {
            LOST, FOUND, DOCUMENT -> "Kotoka Airport, Terminal 3"
            NOTICE -> "Oxford Street, Osu"
            AD -> "East Legon and nearby"
        }

    fun whereLabel(documentState: BulletinDocumentState?): String = when (this) {
        LOST -> "Last seen"
        FOUND -> "Found at"
        NOTICE -> "Where"
        DOCUMENT -> if (documentState == BulletinDocumentState.FOUND) "Found at" else "Last seen"
        AD -> "Area"
    }

    val whenLabel: String
        get() = when (this) {
            NOTICE -> "Date"
            AD -> "Hours"
            else -> "When"
        }
}

internal enum class BulletinDocumentState(val raw: String, val title: String) {
    LOST("LOST", "I lost it"),
    FOUND("FOUND", "I found it"),
}

internal enum class BulletinContactMethod(val raw: String, val title: String) {
    CHAT("CHAT", "Chat"),
    CALL("CALL", "Call"),
    WHATSAPP("WHATSAPP", "WhatsApp"),
}

internal enum class BulletinDuration(val days: Int) {
    WEEK(7),
    MONTH(30);

    val title: String get() = "$days days"
}

data class BulletinPostFields(
    val adType: String,
    val documentState: String?,
    val locationName: String,
    val happenedAtMillis: Long?,
    val timeNote: String,
    val contactMethods: List<String>,
    val durationDays: Int,
)

internal val Advertisement.isBulletinAd: Boolean
    get() = adType.trim().isNotEmpty()

internal val Advertisement.bulletinType: BulletinAdType
    get() = BulletinAdType.entries.firstOrNull { it.raw.equals(adType.trim(), ignoreCase = true) }
        ?: BulletinAdType.AD

internal val Advertisement.bulletinDocumentState: BulletinDocumentState?
    get() {
        if (bulletinType != BulletinAdType.DOCUMENT) return null
        return BulletinDocumentState.entries.firstOrNull { it.raw.equals(documentState.trim(), ignoreCase = true) }
    }

internal val Advertisement.isFoundDocument: Boolean
    get() = bulletinDocumentState == BulletinDocumentState.FOUND

internal val Advertisement.isResolved: Boolean
    get() = status.trim().equals("RESOLVED", ignoreCase = true)

internal val Advertisement.isLostUrgent: Boolean
    get() = !isResolved && (bulletinType == BulletinAdType.LOST || bulletinDocumentState == BulletinDocumentState.LOST)

internal val Advertisement.bulletinBadgeTitle: String
    get() {
        if (isResolved) {
            return if (bulletinType == BulletinAdType.LOST || bulletinDocumentState == BulletinDocumentState.LOST) {
                "FOUND ✓"
            } else {
                "RESOLVED"
            }
        }
        return when (bulletinDocumentState) {
            BulletinDocumentState.LOST -> "LOST DOCUMENT"
            BulletinDocumentState.FOUND -> "FOUND DOCUMENT"
            null -> bulletinType.title.uppercase(Locale.US)
        }
    }

internal val Advertisement.bulletinTint: Color
    get() {
        if (isResolved) return Color(0xFF16A34A)
        return when (bulletinDocumentState) {
            BulletinDocumentState.LOST -> Color(0xFFDC2626)
            BulletinDocumentState.FOUND -> Color(0xFF16A34A)
            null -> bulletinType.tint
        }
    }

internal val Advertisement.bulletinBoldGradient: List<Color>
    get() {
        val sunset = listOf(Color(0xFFFA7833), Color(0xFFE84278))
        val rose = listOf(Color(0xFFED454A), Color(0xFFCC296B))
        val mint = listOf(Color(0xFF21A866), Color(0xFF0D8F94))
        val ocean = listOf(Color(0xFF3380F5), Color(0xFF5C54E6))
        val violet = listOf(Color(0xFF6159EB), Color(0xFF994DE0))
        if (isResolved) return mint
        return when (bulletinDocumentState) {
            BulletinDocumentState.LOST -> rose
            BulletinDocumentState.FOUND -> mint
            null -> when (bulletinType) {
                BulletinAdType.LOST -> rose
                BulletinAdType.FOUND -> mint
                BulletinAdType.NOTICE -> ocean
                BulletinAdType.DOCUMENT -> violet
                BulletinAdType.AD -> sunset
            }
        }
    }

internal val Advertisement.bulletinContactMethods: List<BulletinContactMethod>
    get() {
        val hasPhone = ownerPhone.trim().isNotEmpty()
        if (contactMethods.isEmpty()) {
            return if (hasPhone) listOf(BulletinContactMethod.CHAT, BulletinContactMethod.CALL)
            else listOf(BulletinContactMethod.CHAT)
        }
        val usable = contactMethods.mapNotNull { raw ->
            BulletinContactMethod.entries.firstOrNull { it.raw.equals(raw.trim(), ignoreCase = true) }
        }.filter { it == BulletinContactMethod.CHAT || hasPhone }
        return BulletinContactMethod.entries.filter { it in usable }
    }

internal val Advertisement.bulletinIsExpired: Boolean
    get() {
        val expires = expiresAt?.toDate()?.time ?: return false
        return expires <= System.currentTimeMillis()
    }

internal val Advertisement.bulletinDaysLeft: Int?
    get() {
        val expires = expiresAt?.toDate()?.time ?: return null
        val remaining = expires - System.currentTimeMillis()
        return maxOf(0, TimeUnit.MILLISECONDS.toDays(remaining + TimeUnit.DAYS.toMillis(1) - 1).toInt())
    }

internal val Advertisement.bulletinExpiryLabel: String?
    get() {
        if (isResolved) return null
        val days = bulletinDaysLeft ?: return null
        return when (days) {
            0 -> "Ends today"
            1 -> "1 day left"
            else -> "$days days left"
        }
    }

internal val Advertisement.bulletinLocation: String?
    get() = locationName.trim().takeIf { it.isNotEmpty() }

internal val Advertisement.bulletinWhenText: String?
    get() {
        val parts = mutableListOf<String>()
        happenedAt?.toDate()?.let { date ->
            parts += SimpleDateFormat("EEE d MMM", Locale.getDefault()).format(date)
        }
        timeNote.trim().takeIf { it.isNotEmpty() }?.let { parts += it }
        return parts.takeIf { it.isNotEmpty() }?.joinToString(", ")
    }

internal val Advertisement.bulletinSnippet: String
    get() = description.trim().lineSequence().firstOrNull().orEmpty()

internal val Advertisement.bulletinShareText: String
    get() = buildList {
        add("$bulletinBadgeTitle: ${title.ifBlank { "Ad" }}")
        bulletinLocation?.let { add("${bulletinType.whereLabel(bulletinDocumentState)}: $it") }
        bulletinWhenText?.let { add("${bulletinType.whenLabel}: $it") }
        bulletinSnippet.takeIf { it.isNotEmpty() }?.let { add(it) }
        add("Shared from the Volunteers App board")
    }.joinToString("\n")

internal fun Advertisement.bulletinPhotos(): List<GarageSaleMedia> {
    if (isFoundDocument) return emptyList()
    val source = if (media.isNotEmpty()) media else mediaUrls.map { GarageSaleMedia(url = it, type = "image", name = "Image") }
    return source.filter { item ->
        item.url.isNotBlank() && (item.type.equals("image", ignoreCase = true) || item.type.isBlank())
    }
}

internal fun Advertisement.bulletinSearchText(): String =
    listOf(title, description, locationName, sponsor, timeNote, bulletinType.title)
        .joinToString(" ")
        .lowercase(Locale.getDefault())

internal fun Advertisement.isPendingForOwner(ownerId: String): Boolean {
    if (ownerId.isBlank() || this.ownerId.trim() != ownerId.trim() || isDeleted) return false
    val normalized = status.trim().uppercase(Locale.US)
    val payment = paymentStatus.trim().uppercase(Locale.US)
    if (normalized == "INACTIVE") return true
    return payment.startsWith("AWAITING") || payment == "COLLECTION_PENDING"
}

internal fun Advertisement.isPubliclyVisibleAd(nowMs: Long = System.currentTimeMillis()): Boolean {
    if (isDeleted) return false
    val normalized = status.trim().uppercase(Locale.US).ifEmpty { "ACTIVE" }
    if (normalized in setOf("DELETED", "REMOVED", "INACTIVE", "REJECTED", "HIDDEN", "ARCHIVED", "CLOSED", "DISABLED")) {
        return false
    }
    val expires = expiresAt?.toDate()?.time
    return expires == null || expires > nowMs
}

internal data class BulletinBoardSection(
    val id: String,
    val title: String,
    val ads: List<Advertisement>,
)

internal fun bulletinBoardSections(ads: List<Advertisement>, nowMs: Long = System.currentTimeMillis()): List<BulletinBoardSection> {
    val calendar = Calendar.getInstance()
    val urgent = mutableListOf<Advertisement>()
    val today = mutableListOf<Advertisement>()
    val week = mutableListOf<Advertisement>()
    val earlier = mutableListOf<Advertisement>()
    val resolved = mutableListOf<Advertisement>()
    val sorted = ads.sortedByDescending { it.timestamp?.toDate()?.time ?: 0L }
    for (ad in sorted) {
        val posted = ad.timestamp?.toDate()?.time ?: nowMs
        when {
            ad.isResolved -> resolved += ad
            ad.isLostUrgent && nowMs - posted < TimeUnit.HOURS.toMillis(72) -> urgent += ad
            isSameDay(calendar, posted, nowMs) -> today += ad
            nowMs - posted < TimeUnit.DAYS.toMillis(7) -> week += ad
            else -> earlier += ad
        }
    }
    return listOf(
        BulletinBoardSection("urgent", "Urgent · lost recently", urgent),
        BulletinBoardSection("today", "Today", today),
        BulletinBoardSection("week", "This week", week),
        BulletinBoardSection("earlier", "Earlier", earlier),
        BulletinBoardSection("resolved", "Resolved", resolved),
    ).filter { it.ads.isNotEmpty() }
}

private fun isSameDay(calendar: Calendar, firstMs: Long, secondMs: Long): Boolean {
    calendar.time = Date(firstMs)
    val year = calendar.get(Calendar.YEAR)
    val day = calendar.get(Calendar.DAY_OF_YEAR)
    calendar.time = Date(secondMs)
    return year == calendar.get(Calendar.YEAR) && day == calendar.get(Calendar.DAY_OF_YEAR)
}

internal data class SponsoredAdMediaTile(
    val ad: Advertisement,
    val media: GarageSaleMedia,
    val mediaIndex: Int,
)

internal fun advertisementMediaTiles(ads: List<Advertisement>): List<SponsoredAdMediaTile> =
    ads.flatMap { ad ->
        val media = if (ad.isFoundDocument) emptyList() else {
            val source = if (ad.media.isNotEmpty()) ad.media else ad.mediaUrls.map {
                GarageSaleMedia(url = it, type = "image", name = "Image")
            }
            source.filter { it.url.isNotBlank() }
        }
        media.mapIndexed { index, item -> SponsoredAdMediaTile(ad, item, index) }
    }

internal data class SponsoredGarageMediaTile(
    val sale: GarageSale,
    val media: GarageSaleMedia,
    val mediaIndex: Int,
)

internal fun garageMediaTiles(sales: List<GarageSale>): List<SponsoredGarageMediaTile> =
    sales.flatMap { sale ->
        sale.media.filter { it.url.isNotBlank() }.mapIndexed { index, item ->
            SponsoredGarageMediaTile(sale, item, index)
        }
    }
