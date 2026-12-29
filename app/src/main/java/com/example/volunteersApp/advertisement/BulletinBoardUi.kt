package com.example.volunteersApp.advertisement

import android.content.Intent
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.CalendarMonth
import androidx.compose.material.icons.filled.Campaign
import androidx.compose.material.icons.filled.LocationOn
import androidx.compose.material.icons.filled.Phone
import androidx.compose.material.icons.filled.PlayCircle
import androidx.compose.material.icons.filled.Share
import androidx.compose.material.icons.automirrored.filled.Chat
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextDecoration
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import coil.compose.AsyncImage

@Composable
internal fun BulletinFilterChips(
    ads: List<Advertisement>,
    selected: BulletinAdType?,
    onSelected: (BulletinAdType?) -> Unit,
    modifier: Modifier = Modifier,
) {
    Row(
        modifier = modifier
            .fillMaxWidth()
            .horizontalScroll(rememberScrollState()),
        horizontalArrangement = Arrangement.spacedBy(8.dp)
    ) {
        BulletinChip(
            title = "All",
            count = ads.size,
            selected = selected == null,
            tint = SponsoredA11yPalette.textPrimary,
            onClick = { onSelected(null) }
        )
        BulletinAdType.entries.forEach { type ->
            BulletinChip(
                title = type.title,
                count = ads.count { it.bulletinType == type },
                selected = selected == type,
                tint = type.tint,
                onClick = { onSelected(if (selected == type) null else type) }
            )
        }
    }
}

@Composable
private fun BulletinChip(
    title: String,
    count: Int,
    selected: Boolean,
    tint: Color,
    onClick: () -> Unit,
) {
    Surface(
        onClick = onClick,
        shape = RoundedCornerShape(999.dp),
        color = if (selected) tint else SponsoredA11yPalette.cardSurface,
        border = BorderStroke(1.dp, if (selected) tint else SponsoredA11yPalette.cardBorder)
    ) {
        Text(
            text = if (count > 0) "$title $count" else title,
            modifier = Modifier.padding(horizontal = 12.dp, vertical = 8.dp),
            style = MaterialTheme.typography.labelLarge,
            fontWeight = FontWeight.SemiBold,
            color = if (selected) Color.White else tint
        )
    }
}

@Composable
internal fun BulletinAdCard(
    ad: Advertisement,
    isOwner: Boolean,
    bold: Boolean,
    onOpen: () -> Unit,
    modifier: Modifier = Modifier,
) {
    val context = LocalContext.current
    val primary = if (bold) Color.White else SponsoredA11yPalette.textPrimary
    val secondary = if (bold) Color.White else SponsoredA11yPalette.textSecondary
    val cardLineStyle = MaterialTheme.typography.bodySmall
    val accent = if (bold) Color.White else ad.bulletinTint
    val photo = ad.bulletinPhotos().firstOrNull()?.url
    Surface(
        modifier = modifier.fillMaxWidth(),
        onClick = onOpen,
        shape = RoundedCornerShape(18.dp),
        color = Color.Transparent,
        border = BorderStroke(
            width = if (ad.isLostUrgent) 1.5.dp else 1.dp,
            color = when {
                ad.isLostUrgent && bold -> Color.White.copy(alpha = 0.5f)
                ad.isLostUrgent -> Color(0xFFDC2626).copy(alpha = 0.45f)
                bold -> Color.White.copy(alpha = 0.12f)
                else -> ad.bulletinTint.copy(alpha = 0.22f)
            }
        )
    ) {
        Column(
            modifier = Modifier
                .background(
                    if (bold) Brush.linearGradient(ad.bulletinBoldGradient)
                    else Brush.linearGradient(
                        listOf(
                            ad.bulletinTint.copy(alpha = 0.08f),
                            SponsoredA11yPalette.cardSurface
                        )
                    )
                )
                .padding(14.dp),
            verticalArrangement = Arrangement.spacedBy(10.dp)
        ) {
            Row(horizontalArrangement = Arrangement.spacedBy(12.dp), verticalAlignment = Alignment.Top) {
                Surface(
                    modifier = Modifier.size(44.dp),
                    shape = RoundedCornerShape(12.dp),
                    color = if (bold) Color.White.copy(alpha = 0.18f) else ad.bulletinTint.copy(alpha = 0.14f)
                ) {
                    Box(contentAlignment = Alignment.Center) {
                        Icon(ad.bulletinType.icon, contentDescription = null, tint = accent)
                    }
                }
                Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                        Surface(
                            shape = RoundedCornerShape(999.dp),
                            color = if (bold) Color.White else ad.bulletinTint.copy(alpha = 0.14f)
                        ) {
                            Text(
                                ad.bulletinBadgeTitle,
                                modifier = Modifier.padding(horizontal = 8.dp, vertical = 3.dp),
                                style = MaterialTheme.typography.labelSmall,
                                fontWeight = FontWeight.Bold,
                                color = if (bold) ad.bulletinTint else ad.bulletinTint
                            )
                        }
                        if (isOwner) {
                            Text("Yours", style = MaterialTheme.typography.labelSmall, color = secondary)
                        }
                        Spacer(Modifier.weight(1f))
                        ad.timestamp?.toDate()?.time?.let { posted ->
                            Text(relativePostedLabel(posted), style = MaterialTheme.typography.labelSmall, color = secondary)
                        }
                    }
                    Text(
                        ad.title.ifBlank { "Untitled" },
                        style = MaterialTheme.typography.titleMedium,
                        fontWeight = FontWeight.Bold,
                        color = primary,
                        maxLines = 2,
                        overflow = TextOverflow.Ellipsis,
                        textDecoration = if (ad.isResolved) TextDecoration.LineThrough else TextDecoration.None
                    )
                    if (ad.bulletinSnippet.isNotEmpty()) {
                        Text(
                            ad.bulletinSnippet,
                            style = cardLineStyle,
                            fontWeight = FontWeight.Medium,
                            color = secondary,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis
                        )
                    }
                    ad.bulletinLocation?.let { place ->
                        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(4.dp)) {
                            Icon(Icons.Default.LocationOn, contentDescription = null, tint = primary, modifier = Modifier.size(14.dp))
                            Text(
                                place,
                                style = cardLineStyle,
                                fontWeight = FontWeight.Medium,
                                color = primary,
                                maxLines = 1,
                                overflow = TextOverflow.Ellipsis
                            )
                        }
                    }
                    ad.bulletinWhenText?.let { whenText ->
                        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(4.dp)) {
                            Icon(Icons.Default.CalendarMonth, contentDescription = null, tint = secondary, modifier = Modifier.size(14.dp))
                            Text(
                                whenText,
                                style = cardLineStyle,
                                fontWeight = FontWeight.Medium,
                                color = secondary,
                                maxLines = 1,
                                overflow = TextOverflow.Ellipsis
                            )
                        }
                    }
                }
                if (photo != null) {
                    AsyncImage(
                        model = photo,
                        contentDescription = null,
                        modifier = Modifier
                            .size(60.dp)
                            .clip(RoundedCornerShape(10.dp)),
                        contentScale = ContentScale.Crop
                    )
                }
            }
            Row(verticalAlignment = Alignment.CenterVertically) {
                Row(horizontalArrangement = Arrangement.spacedBy(10.dp), modifier = Modifier.weight(1f)) {
                    ad.bulletinContactMethods.forEach { method ->
                        Icon(
                            imageVector = when (method) {
                                BulletinContactMethod.CHAT -> Icons.AutoMirrored.Filled.Chat
                                BulletinContactMethod.CALL -> Icons.Default.Phone
                                BulletinContactMethod.WHATSAPP -> Icons.AutoMirrored.Filled.Chat
                            },
                            contentDescription = method.title,
                            tint = secondary,
                            modifier = Modifier.size(16.dp)
                        )
                    }
                }
                ad.bulletinExpiryLabel?.let { label ->
                    val soon = (ad.bulletinDaysLeft ?: 99) <= 2
                    Text(
                        label,
                        style = MaterialTheme.typography.labelSmall,
                        fontWeight = if (soon) FontWeight.Bold else FontWeight.SemiBold,
                        color = if (soon && !bold) Color(0xFFEA580C) else secondary
                    )
                    Spacer(Modifier.width(8.dp))
                }
                IconButton(
                    onClick = {
                        context.startActivity(
                            Intent.createChooser(
                                Intent(Intent.ACTION_SEND).apply {
                                    type = "text/plain"
                                    putExtra(Intent.EXTRA_TEXT, ad.bulletinShareText)
                                },
                                "Share ad"
                            )
                        )
                    },
                    modifier = Modifier.size(32.dp)
                ) {
                    Icon(Icons.Default.Share, contentDescription = "Share", tint = accent, modifier = Modifier.size(18.dp))
                }
            }
        }
    }
}

@Composable
internal fun SponsoredAdMediaDiscoverRow(
    tiles: List<SponsoredAdMediaTile>,
    onOpen: (Advertisement) -> Unit,
    modifier: Modifier = Modifier,
) {
    Row(modifier = modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        tiles.forEach { tile ->
            SponsoredMediaDiscoverTile(
                title = tile.ad.title.ifBlank { "Ad" },
                subtitle = tile.ad.bulletinBadgeTitle,
                imageUrl = tile.media.url.takeIf { tile.media.type.equals("image", true) || tile.media.type.isBlank() },
                isVideo = tile.media.type.equals("video", true),
                onClick = { onOpen(tile.ad) },
                modifier = Modifier.weight(1f)
            )
        }
        repeat((3 - tiles.size).coerceAtLeast(0)) { Spacer(Modifier.weight(1f)) }
    }
}

@Composable
internal fun SponsoredGarageMediaDiscoverRow(
    tiles: List<SponsoredGarageMediaTile>,
    onOpen: (GarageSale) -> Unit,
    modifier: Modifier = Modifier,
) {
    Row(modifier = modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        tiles.forEach { tile ->
            SponsoredMediaDiscoverTile(
                title = tile.sale.title.ifBlank { "Garage sale" },
                subtitle = tile.sale.saleTypeValue.label,
                imageUrl = tile.media.url.takeIf { tile.media.type.equals("image", true) || tile.media.type.isBlank() },
                isVideo = tile.media.type.equals("video", true),
                onClick = { onOpen(tile.sale) },
                modifier = Modifier.weight(1f)
            )
        }
        repeat((3 - tiles.size).coerceAtLeast(0)) { Spacer(Modifier.weight(1f)) }
    }
}

@Composable
private fun SponsoredMediaDiscoverTile(
    title: String,
    subtitle: String,
    imageUrl: String?,
    isVideo: Boolean,
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
) {
    Column(
        modifier = modifier
            .fillMaxWidth()
            .clickable(onClick = onClick)
            .semantics { contentDescription = "$title, $subtitle" },
        verticalArrangement = Arrangement.spacedBy(6.dp)
    ) {
        Surface(
            modifier = Modifier
                .fillMaxWidth()
                .aspectRatio(1f),
            shape = RoundedCornerShape(14.dp),
            color = SponsoredA11yPalette.cardSurfaceSoft,
            border = BorderStroke(1.dp, Color.Black.copy(alpha = 0.06f))
        ) {
            Box(Modifier.fillMaxSize()) {
                if (imageUrl != null) {
                    AsyncImage(
                        model = imageUrl,
                        contentDescription = null,
                        modifier = Modifier.fillMaxSize(),
                        contentScale = ContentScale.Crop
                    )
                } else {
                    Icon(
                        if (isVideo) Icons.Default.PlayCircle else Icons.Default.Campaign,
                        contentDescription = null,
                        tint = SponsoredA11yPalette.textSecondary,
                        modifier = Modifier
                            .align(Alignment.Center)
                            .size(28.dp)
                    )
                }
                if (isVideo) {
                    Surface(
                        modifier = Modifier
                            .align(Alignment.TopStart)
                            .padding(6.dp)
                            .size(22.dp),
                        shape = CircleShape,
                        color = Color.Black.copy(alpha = 0.55f)
                    ) {
                        Icon(
                            Icons.Default.PlayCircle,
                            contentDescription = "Video",
                            tint = Color.White,
                            modifier = Modifier
                                .padding(3.dp)
                                .size(16.dp)
                        )
                    }
                }
            }
        }
        Text(
            title,
            modifier = Modifier
                .fillMaxWidth()
                .padding(horizontal = 2.dp),
            style = MaterialTheme.typography.bodySmall,
            fontWeight = FontWeight.SemiBold,
            color = SponsoredA11yPalette.textPrimary,
            maxLines = 1,
            overflow = TextOverflow.Ellipsis
        )
        Text(
            subtitle,
            modifier = Modifier
                .fillMaxWidth()
                .padding(horizontal = 2.dp),
            style = MaterialTheme.typography.bodySmall,
            fontWeight = FontWeight.SemiBold,
            color = SponsoredA11yPalette.textPrimary,
            maxLines = 1,
            overflow = TextOverflow.Ellipsis
        )
    }
}

@Composable
internal fun SponsoredLoopNavigatorCard(
    title: String,
    subtitle: String,
    countText: String,
    icon: androidx.compose.ui.graphics.vector.ImageVector,
    gradient: List<Color>,
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
) {
    Surface(
        modifier = modifier.fillMaxWidth(),
        onClick = onClick,
        shape = RoundedCornerShape(20.dp),
        color = Color.Transparent
    ) {
        Column(
            modifier = Modifier
                .background(Brush.linearGradient(gradient))
                .padding(16.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp)
        ) {
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                Surface(shape = RoundedCornerShape(999.dp), color = Color.White.copy(alpha = 0.18f), modifier = Modifier.size(34.dp)) {
                    Box(contentAlignment = Alignment.Center) {
                        Icon(icon, contentDescription = null, tint = Color.White, modifier = Modifier.size(18.dp))
                    }
                }
                Column(Modifier.weight(1f)) {
                    Text(title, color = Color.White, fontWeight = FontWeight.Bold, style = MaterialTheme.typography.titleMedium)
                    Text(subtitle, color = Color.White, style = MaterialTheme.typography.bodySmall, maxLines = 2)
                }
                Surface(shape = RoundedCornerShape(999.dp), color = Color.White.copy(alpha = 0.18f)) {
                    Text(countText, modifier = Modifier.padding(horizontal = 9.dp, vertical = 6.dp), color = Color.White, style = MaterialTheme.typography.labelMedium, fontWeight = FontWeight.SemiBold)
                }
            }
            Text("Open", color = Color.White, style = MaterialTheme.typography.labelLarge, fontWeight = FontWeight.SemiBold)
        }
    }
}

private fun relativePostedLabel(postedMs: Long): String {
    val delta = System.currentTimeMillis() - postedMs
    val minutes = delta / 60_000L
    return when {
        minutes < 1 -> "Just now"
        minutes < 60 -> "${minutes}m"
        minutes < 1_440 -> "${minutes / 60}h"
        minutes < 10_080 -> "${minutes / 1_440}d"
        else -> java.text.SimpleDateFormat("d MMM", java.util.Locale.getDefault()).format(java.util.Date(postedMs))
    }
}
