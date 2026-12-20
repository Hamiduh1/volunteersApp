package com.example.volunteersApp.advertisement

import android.content.Intent
import android.net.Uri
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material.icons.filled.CalendarMonth
import androidx.compose.material.icons.filled.LocationOn
import androidx.compose.material.icons.filled.Share
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.TopAppBar
import androidx.compose.material3.TopAppBarDefaults
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextDecoration
import androidx.compose.ui.unit.dp
import coil.compose.AsyncImage

@OptIn(ExperimentalMaterial3Api::class)
@Composable
internal fun BulletinAdDetailScreen(
    ad: Advertisement,
    isOwner: Boolean,
    onNavigateUp: () -> Unit,
    onEdit: () -> Unit,
    onDelete: () -> Unit,
    onResolve: () -> Unit,
    onChat: () -> Unit,
) {
    val context = LocalContext.current
    var confirmResolve by remember { mutableStateOf(false) }
    val photos = ad.bulletinPhotos()

    if (confirmResolve) {
        AlertDialog(
            onDismissRequest = { confirmResolve = false },
            title = { Text(if (ad.isLostUrgent) "Mark as found?" else "Mark as resolved?") },
            text = { Text("Everyone will see it's resolved, and the ad comes down in 24 hours.") },
            confirmButton = {
                TextButton(onClick = {
                    confirmResolve = false
                    onResolve()
                }) { Text(if (ad.isLostUrgent) "Mark as found" else "Mark as resolved") }
            },
            dismissButton = { TextButton(onClick = { confirmResolve = false }) { Text("Cancel") } }
        )
    }

    Scaffold(
        containerColor = SponsoredA11yPalette.pageBackground,
        topBar = {
            TopAppBar(
                title = { Text(ad.bulletinType.title, fontWeight = FontWeight.Bold) },
                navigationIcon = {
                    IconButton(onClick = onNavigateUp) {
                        Icon(Icons.AutoMirrored.Filled.ArrowBack, contentDescription = "Back")
                    }
                },
                actions = {
                    IconButton(onClick = {
                        context.startActivity(
                            Intent.createChooser(
                                Intent(Intent.ACTION_SEND).apply {
                                    type = "text/plain"
                                    putExtra(Intent.EXTRA_TEXT, ad.bulletinShareText)
                                },
                                "Share ad"
                            )
                        )
                    }) {
                        Icon(Icons.Default.Share, contentDescription = "Share")
                    }
                },
                colors = TopAppBarDefaults.topAppBarColors(
                    containerColor = SponsoredA11yPalette.cardSurface,
                    titleContentColor = SponsoredA11yPalette.textPrimary
                )
            )
        },
        bottomBar = {
            Surface(color = SponsoredA11yPalette.cardSurface, shadowElevation = 6.dp) {
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .navigationBarsPadding()
                        .padding(16.dp),
                    horizontalArrangement = Arrangement.spacedBy(10.dp)
                ) {
                    if (isOwner) {
                        if (!ad.isResolved && ad.isBulletinAd) {
                            Button(onClick = { confirmResolve = true }, modifier = Modifier.weight(1f)) {
                                Text(if (ad.isLostUrgent) "Mark found" else "Resolved")
                            }
                        }
                        OutlinedButton(onClick = onEdit, modifier = Modifier.weight(1f)) { Text("Edit") }
                        OutlinedButton(onClick = onDelete, modifier = Modifier.weight(1f)) { Text("Delete") }
                    } else {
                        if (BulletinContactMethod.CHAT in ad.bulletinContactMethods) {
                            Button(onClick = onChat, modifier = Modifier.weight(1f)) { Text("Chat") }
                        }
                        if (BulletinContactMethod.CALL in ad.bulletinContactMethods && ad.ownerPhone.isNotBlank()) {
                            OutlinedButton(
                                onClick = {
                                    context.startActivity(Intent(Intent.ACTION_DIAL, Uri.parse("tel:${ad.ownerPhone.filter { it.isDigit() || it == '+' }}")))
                                },
                                modifier = Modifier.weight(1f)
                            ) { Text("Call") }
                        }
                        if (BulletinContactMethod.WHATSAPP in ad.bulletinContactMethods && ad.ownerPhone.filter { it.isDigit() }.length >= 7) {
                            OutlinedButton(
                                onClick = {
                                    val digits = ad.ownerPhone.filter { it.isDigit() }
                                    context.startActivity(Intent(Intent.ACTION_VIEW, Uri.parse("https://wa.me/$digits")))
                                },
                                modifier = Modifier.weight(1f)
                            ) { Text("WhatsApp") }
                        }
                    }
                }
            }
        }
    ) { padding ->
        Column(
            modifier = Modifier
                .fillMaxSize()
                .padding(padding)
                .verticalScroll(rememberScrollState())
                .padding(16.dp),
            verticalArrangement = Arrangement.spacedBy(14.dp)
        ) {
            Surface(shape = RoundedCornerShape(20.dp), color = ad.bulletinTint.copy(alpha = 0.10f)) {
                Column(Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    Text(ad.bulletinBadgeTitle, color = ad.bulletinTint, fontWeight = FontWeight.Bold)
                    Text(
                        ad.title.ifBlank { "Untitled" },
                        style = MaterialTheme.typography.headlineSmall,
                        fontWeight = FontWeight.Bold,
                        textDecoration = if (ad.isResolved) TextDecoration.LineThrough else TextDecoration.None
                    )
                    Text(
                        if (isOwner) "Posted by you" else "Posted by ${ad.sponsor.ifBlank { "a neighbor" }}",
                        color = SponsoredA11yPalette.textSecondary
                    )
                    ad.bulletinExpiryLabel?.let {
                        Text(it, color = SponsoredA11yPalette.textSecondary, style = MaterialTheme.typography.bodySmall)
                    }
                    if (ad.isResolved) {
                        Text("The poster marked this as resolved.", color = ad.bulletinTint, fontWeight = FontWeight.SemiBold)
                    }
                }
            }

            if (ad.bulletinLocation != null || ad.bulletinWhenText != null) {
                Surface(shape = RoundedCornerShape(16.dp), color = SponsoredA11yPalette.cardSurface) {
                    Column(Modifier.padding(14.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
                        ad.bulletinLocation?.let { place ->
                            Row(verticalAlignment = Alignment.Top, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                                Icon(Icons.Default.LocationOn, contentDescription = null, tint = ad.bulletinTint)
                                Column(Modifier.weight(1f)) {
                                    Text(ad.bulletinType.whereLabel(ad.bulletinDocumentState), style = MaterialTheme.typography.labelSmall, color = SponsoredA11yPalette.textSecondary)
                                    Text(place)
                                }
                                TextButton(onClick = {
                                    context.startActivity(Intent(Intent.ACTION_VIEW, Uri.parse("geo:0,0?q=${Uri.encode(place)}")))
                                }) { Text("Maps") }
                            }
                        }
                        ad.bulletinWhenText?.let { whenText ->
                            Row(verticalAlignment = Alignment.Top, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                                Icon(Icons.Default.CalendarMonth, contentDescription = null, tint = ad.bulletinTint)
                                Column {
                                    Text(ad.bulletinType.whenLabel, style = MaterialTheme.typography.labelSmall, color = SponsoredA11yPalette.textSecondary)
                                    Text(whenText)
                                }
                            }
                        }
                    }
                }
            }

            if (ad.description.isNotBlank()) {
                Surface(shape = RoundedCornerShape(16.dp), color = SponsoredA11yPalette.cardSurface) {
                    Text(ad.description, modifier = Modifier.padding(14.dp), style = MaterialTheme.typography.bodyLarge)
                }
            }

            if (photos.isNotEmpty()) {
                Row(
                    modifier = Modifier.horizontalScroll(rememberScrollState()),
                    horizontalArrangement = Arrangement.spacedBy(8.dp)
                ) {
                    photos.forEach { photo ->
                        AsyncImage(
                            model = photo.url,
                            contentDescription = null,
                            modifier = Modifier
                                .size(110.dp)
                                .clip(RoundedCornerShape(14.dp)),
                            contentScale = ContentScale.Crop
                        )
                    }
                }
            } else if (ad.isFoundDocument) {
                Text(
                    "Photos are hidden on found documents to protect the owner's identity.",
                    color = SponsoredA11yPalette.textSecondary,
                    style = MaterialTheme.typography.bodySmall
                )
            }

            val site = ad.targetUrl.trim()
            if (site.startsWith("https://", ignoreCase = true)) {
                TextButton(onClick = { context.startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(site))) }) {
                    Text("Open website")
                }
            }
            Spacer(Modifier.height(8.dp))
        }
    }
}
