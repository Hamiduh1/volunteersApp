package com.example.volunteersApp.marketplace

import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Favorite
import androidx.compose.material.icons.filled.FavoriteBorder
import androidx.compose.material.icons.filled.PlayCircle
import androidx.compose.material.icons.filled.Storefront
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
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import coil.compose.AsyncImage
import coil.request.ImageRequest
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale

internal fun marketplacePriceLabel(value: Double): String = String.format(Locale.US, "$%.2f", value)

internal fun marketplaceMemberSinceLabel(millis: Long?): String? {
    if (millis == null || millis <= 0L) return null
    return "Member since " + SimpleDateFormat("MMM yyyy", Locale.getDefault()).format(Date(millis))
}

internal fun marketplaceStatusLabel(status: String): String? {
    val normalized = status.trim().uppercase(Locale.US).ifBlank { "AVAILABLE" }
    if (normalized == "AVAILABLE") return null
    return normalized.lowercase(Locale.US)
        .replace('_', ' ')
        .replace('-', ' ')
        .replaceFirstChar { it.titlecase(Locale.US) }
}

@Composable
internal fun MarketplaceGridCard(
    item: MarketplaceItem,
    isOwner: Boolean,
    distanceText: String?,
    isSaved: Boolean,
    onToggleSave: (() -> Unit)?,
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
) {
    val context = LocalContext.current
    val coverUrl = item.coverImageUrl()
    val hasVideo = item.galleryForPager().any { it.kind == MarketplaceMediaKind.VIDEO }
    val title = item.title.ifBlank { "Untitled" }
    val priceLabel = marketplacePriceLabel(item.price)
    val statusLabel = marketplaceStatusLabel(item.status)

    Column(
        modifier = modifier
            .fillMaxWidth()
            .clickable(onClick = onClick)
            .semantics {
                contentDescription = buildString {
                    append(title)
                    append(", ")
                    append(priceLabel)
                    if (statusLabel != null) {
                        append(", ")
                        append(statusLabel)
                    }
                }
            },
        verticalArrangement = Arrangement.spacedBy(6.dp)
    ) {
        Surface(
            modifier = Modifier
                .fillMaxWidth()
                .aspectRatio(1f),
            shape = RoundedCornerShape(14.dp),
            color = MarketplaceA11yPalette.cardSurfaceSoft,
            border = BorderStroke(1.dp, Color.Black.copy(alpha = 0.06f))
        ) {
            Box(modifier = Modifier.fillMaxSize()) {
                if (coverUrl != null) {
                    AsyncImage(
                        model = ImageRequest.Builder(context).data(coverUrl).crossfade(200).build(),
                        contentDescription = null,
                        modifier = Modifier.fillMaxSize(),
                        contentScale = ContentScale.Crop
                    )
                } else {
                    Icon(
                        imageVector = if (hasVideo) Icons.Default.PlayCircle else Icons.Default.Storefront,
                        contentDescription = null,
                        modifier = Modifier
                            .align(Alignment.Center)
                            .size(32.dp),
                        tint = MarketplaceA11yPalette.textSecondary
                    )
                }
                if (hasVideo) {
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
                            contentDescription = "Video listing",
                            tint = Color.White,
                            modifier = Modifier
                                .padding(3.dp)
                                .size(16.dp)
                        )
                    }
                }
                if (statusLabel != null) {
                    Surface(
                        modifier = Modifier
                            .align(Alignment.BottomStart)
                            .padding(6.dp),
                        shape = RoundedCornerShape(8.dp),
                        color = Color.Black.copy(alpha = 0.72f)
                    ) {
                        Text(
                            text = statusLabel,
                            modifier = Modifier.padding(horizontal = 6.dp, vertical = 3.dp),
                            style = MaterialTheme.typography.labelSmall,
                            fontWeight = FontWeight.Bold,
                            color = Color.White,
                            maxLines = 1
                        )
                    }
                }
                if (!isOwner && onToggleSave != null) {
                    Surface(
                        modifier = Modifier
                            .align(Alignment.TopEnd)
                            .padding(4.dp)
                            .size(36.dp),
                        shape = CircleShape,
                        color = Color.White
                    ) {
                        IconButton(onClick = onToggleSave) {
                            Icon(
                                imageVector = if (isSaved) Icons.Default.Favorite else Icons.Default.FavoriteBorder,
                                contentDescription = if (isSaved) "Remove from Saved" else "Save listing",
                                tint = if (isSaved) MaterialTheme.colorScheme.error else MarketplaceA11yPalette.textPrimary,
                                modifier = Modifier.size(18.dp)
                            )
                        }
                    }
                }
            }
        }

        Text(
            text = title,
            modifier = Modifier
                .fillMaxWidth()
                .padding(horizontal = 2.dp),
            style = MaterialTheme.typography.bodySmall,
            fontWeight = FontWeight.SemiBold,
            color = MarketplaceA11yPalette.textPrimary,
            maxLines = 2,
            overflow = TextOverflow.Ellipsis
        )
    }
}

@Composable
internal fun MarketplaceSmallChip(
    text: String,
    background: Color,
    border: Color,
    textColor: Color,
) {
    Surface(
        shape = RoundedCornerShape(10.dp),
        color = background,
        border = BorderStroke(1.dp, border)
    ) {
        Text(
            text = text,
            modifier = Modifier.padding(horizontal = 8.dp, vertical = 4.dp),
            style = MaterialTheme.typography.labelSmall,
            fontWeight = FontWeight.SemiBold,
            color = textColor,
            maxLines = 1
        )
    }
}

@Composable
internal fun MarketplaceSellerAvatar(
    name: String,
    photoUrl: String?,
    size: Dp,
    modifier: Modifier = Modifier,
) {
    val context = LocalContext.current
    val initials = name.trim()
        .split(Regex("\\s+"))
        .filter { it.isNotBlank() }
        .take(2)
        .joinToString("") { it.first().uppercase() }
        .ifBlank { "?" }
    Box(
        modifier = modifier
            .size(size)
            .clip(CircleShape)
            .background(
                Brush.linearGradient(
                    colors = listOf(
                        MarketplaceA11yPalette.heroGradientStart,
                        MarketplaceA11yPalette.heroGradientEnd
                    )
                )
            ),
        contentAlignment = Alignment.Center
    ) {
        Text(
            text = initials,
            color = Color.White,
            fontWeight = FontWeight.Bold,
            style = if (size >= 64.dp) MaterialTheme.typography.titleLarge else MaterialTheme.typography.titleSmall
        )
        if (!photoUrl.isNullOrBlank()) {
            AsyncImage(
                model = ImageRequest.Builder(context).data(photoUrl).crossfade(200).build(),
                contentDescription = null,
                modifier = Modifier.fillMaxSize(),
                contentScale = ContentScale.Crop
            )
        }
    }
}

@Composable
internal fun MarketplaceGridSkeletonCard() {
    val placeholder = MarketplaceA11yPalette.cardSurfaceSoft
    Column(modifier = Modifier.fillMaxWidth()) {
        Surface(
            modifier = Modifier
                .fillMaxWidth()
                .aspectRatio(1f),
            shape = RoundedCornerShape(14.dp),
            color = placeholder,
            border = BorderStroke(1.dp, Color.Black.copy(alpha = 0.06f))
        ) {}
        Box(
            modifier = Modifier
                .fillMaxWidth()
                .height(28.dp)
                .padding(horizontal = 2.dp, vertical = 6.dp)
        ) {
            Box(
                modifier = Modifier
                    .fillMaxWidth(0.78f)
                    .height(10.dp)
                    .clip(RoundedCornerShape(999.dp))
                    .background(placeholder)
            )
        }
    }
}
