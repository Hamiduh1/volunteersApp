package com.example.volunteersApp.marketplace

import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Favorite
import androidx.compose.material.icons.filled.FavoriteBorder
import androidx.compose.material.icons.filled.KeyboardArrowDown
import androidx.compose.material.icons.filled.PlayCircle
import androidx.compose.material.icons.filled.Storefront
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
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
    val statusLabel = marketplaceStatusLabel(item.status)
    val title = item.title.ifBlank { "Untitled" }

    val locationLine = distanceText?.takeIf { it.isNotBlank() } ?: item.locationName
    val metaLine = listOfNotNull(
        MarketplaceCondition.fromValue(item.condition)?.label ?: item.condition,
        locationLine.takeIf { it.isNotBlank() },
        if (isOwner) "Yours" else null,
        statusLabel
    ).joinToString(" · ")
    val priceLabel = marketplacePriceLabel(item.price)
    var detailsExpanded by remember(item.id) { mutableStateOf(false) }

    Column(modifier = modifier.fillMaxWidth()) {
        Surface(
            modifier = Modifier
                .fillMaxWidth()
                .aspectRatio(1f)
                .clickable(onClick = onClick)
                .semantics { contentDescription = "$title, $priceLabel" },
            shape = RoundedCornerShape(12.dp),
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
                        tint = MarketplaceA11yPalette.textTertiary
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
                if (!isOwner && onToggleSave != null) {
                    Surface(
                        modifier = Modifier
                            .align(Alignment.TopEnd)
                            .padding(4.dp)
                            .size(32.dp),
                        shape = CircleShape,
                        color = Color.White.copy(alpha = 0.92f)
                    ) {
                        IconButton(onClick = onToggleSave) {
                            Icon(
                                imageVector = if (isSaved) Icons.Default.Favorite else Icons.Default.FavoriteBorder,
                                contentDescription = if (isSaved) "Remove from Saved" else "Save listing",
                                tint = if (isSaved) MaterialTheme.colorScheme.error else MarketplaceA11yPalette.textSecondary,
                                modifier = Modifier.size(16.dp)
                            )
                        }
                    }
                }
            }
        }

        Box(modifier = Modifier.fillMaxWidth()) {
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .clip(RoundedCornerShape(8.dp))
                    .clickable { detailsExpanded = true }
                    .padding(top = 2.dp, bottom = 2.dp)
                    .semantics { contentDescription = "Show details for $title" },
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.Center
            ) {
                Icon(
                    imageVector = Icons.Default.KeyboardArrowDown,
                    contentDescription = null,
                    modifier = Modifier.size(18.dp),
                    tint = MarketplaceA11yPalette.textSecondary
                )
            }
            DropdownMenu(
                expanded = detailsExpanded,
                onDismissRequest = { detailsExpanded = false },
                modifier = Modifier.widthIn(max = 220.dp)
            ) {
                DropdownMenuItem(
                    text = {
                        Column(verticalArrangement = Arrangement.spacedBy(2.dp)) {
                            Text(
                                text = title,
                                style = MaterialTheme.typography.bodyMedium,
                                fontWeight = FontWeight.SemiBold,
                                color = MarketplaceA11yPalette.textPrimary,
                                maxLines = 3,
                                overflow = TextOverflow.Ellipsis
                            )
                            Text(
                                text = priceLabel,
                                style = MaterialTheme.typography.labelLarge,
                                fontWeight = FontWeight.Bold,
                                color = MarketplaceA11yPalette.accentBlue
                            )
                            if (metaLine.isNotBlank()) {
                                Text(
                                    text = metaLine,
                                    style = MaterialTheme.typography.bodySmall,
                                    color = MarketplaceA11yPalette.textSecondary,
                                    maxLines = 2,
                                    overflow = TextOverflow.Ellipsis
                                )
                            }
                        }
                    },
                    onClick = {
                        detailsExpanded = false
                        onClick()
                    }
                )
            }
        }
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
            shape = RoundedCornerShape(12.dp),
            color = placeholder,
            border = BorderStroke(1.dp, Color.Black.copy(alpha = 0.06f))
        ) {}
        Box(
            modifier = Modifier
                .fillMaxWidth()
                .height(22.dp),
            contentAlignment = Alignment.Center
        ) {
            Box(
                modifier = Modifier
                    .size(width = 28.dp, height = 8.dp)
                    .clip(RoundedCornerShape(999.dp))
                    .background(placeholder)
            )
        }
    }
}
